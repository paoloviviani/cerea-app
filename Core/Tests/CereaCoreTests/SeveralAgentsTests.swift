#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

/// Several coding agents on a computer (API revision 10).
@MainActor
final class SeveralAgentsTests: CodeModelCase {
    override func setUp() async throws {
        try await super.setUp()
        context.revision = CereaClient.severalAgentsRevision
    }

    private static func agent(_ engine: String, _ state: String = "ready", default chosen: Bool = false) -> [String: Any] {
        var out: [String: Any] = ["engine": engine, "name": engine, "default": chosen, "state": state, "skill": true]
        if state == "ready" { out["engineId"] = engine == "vibe" ? "acp:vibe" : engine }
        return out
    }

    private func installed(_ items: [[String: Any]]) -> FakeCerea.Reply { Scripted.json(["items": items]) }

    private static let two = ["items": [["id": "opencode", "engine": "opencode", "default": true],
                                        ["id": "acp:vibe", "engine": "vibe", "default": false]]]

    private func scriptProfiles(_ profiles: [[String: Any]], default chosen: Any = NSNull()) {
        server.on("GET /agents/profiles", json: ["defaultProfile": chosen, "profiles": profiles])
        server.on("GET /agents/engines", json: Self.two)
        server.on("GET /agents/engines/models", json: ["items": [
            ["id": "pystino/m1", "label": "One", "efforts": []], ["id": "pystino/m2", "label": "Two", "efforts": []],
        ]])
    }

    private var sent: [[String: String]] {
        server.calls("PUT /agents/profiles").last?.body["profiles"] as? [[String: String]] ?? []
    }

    func testAnUnknownStateOrAMissingFieldDoesNotDropAnAgent() async throws {
        server.on("GET /agents/installed", json: ["items": [
            ["engine": "opencode", "name": "opencode", "default": true, "state": "updating", "skill": false],
            ["engine": "goose", "state": "failed", "detail": "no provider"],
        ]])
        let found = try await client.installedAgents(computer: "c1")
        XCTAssertEqual(found.map(\.engine), ["opencode", "goose"])
        XCTAssertNil(found[0].state.known)
        XCTAssertEqual(found[1].name, "goose")
        XCTAssertFalse(found[1].isDefault)
        XCTAssertEqual(found[1].detail, "no provider")
        XCTAssertEqual(server.calls("GET /agents/installed").first?.query["computerId"], "c1")
    }

    func testAnAgentAndAModelAreFoundAsOnTheWeb() throws {
        let agents = [RunningAgent(id: "opencode"), RunningAgent(id: "acp:@mistralai/mistral-vibe")]
        XCTAssertEqual(ComputerAgents.agent("gone", in: agents)?.id, "opencode")
        XCTAssertEqual(ComputerAgents.agent(engine: "vibe", in: agents)?.id, "acp:@mistralai/mistral-vibe")
        XCTAssertNil(ComputerAgents.agent(engine: "goose", in: agents))
        XCTAssertEqual(ComputerAgents.agent(engine: nil, in: agents)?.id, "opencode")
        XCTAssertEqual(ComputerAgents.label("acp:vibe"), "Mistral Vibe")
        XCTAssertEqual(ComputerAgents.label("something"), "something")
        XCTAssertEqual(ComputerAgents.label("acp:@agentclientprotocol/claude-agent-acp"), "Claude Code")
        XCTAssertEqual(ComputerAgents.label("claude"), "Claude Code")

        let models = try JSONDecoder().decode([AgentEngineModel].self, from: Data(
            #"[{"id":"pystino/m","label":"M","efforts":[]},{"id":"own","label":"Own","efforts":[]}]"#.utf8))
        XCTAssertEqual(ComputerAgents.profileModel(models, "m")?.id, "pystino/m")
        XCTAssertEqual(ComputerAgents.profileModel(models, "pystino/m")?.id, "pystino/m")
        XCTAssertEqual(ComputerAgents.profileModel(models, "pystino/own")?.id, "own")
        XCTAssertNil(ComputerAgents.profileModel(models, "other"))
    }

    func testAStartWithoutAnAgentNamesNone() async throws {
        // Only what is sent matters here: the answer is not read.
        server.on("POST /agents", json: [String: Any]())
        _ = try? await client.startAgent(computer: "c1", workspace: "w1", engine: nil, mode: nil, model: nil, title: nil)
        XCTAssertEqual(server.calls("POST /agents").first?.body["computerId"] as? String, "c1")
        XCTAssertNil(server.calls("POST /agents").first?.body["engineId"])
    }

    // MARK: The block on the Computers page

    private func block(_ pacing: Pacing = .real, refreshed: @escaping @MainActor () -> Void = {}) -> ComputerAgentsModel {
        ComputerAgentsModel(context, computer: "c1", running: [RunningAgent(id: "opencode"), RunningAgent(id: "acp:vibe")],
                            profiles: true, pacing: pacing, refresh: refreshed)
    }

    func testTheBlockShowsWhatTheComputerSaidUntilTheListsArrive() async {
        let model = block()
        XCTAssertEqual(model.agents.map(\.name), ["opencode", "Mistral Vibe"])
        XCTAssertEqual(model.agents.map(\.isDefault), [true, false])
        XCTAssertFalse(model.hasProfiles)
        server.on("GET /agents/installed", installed([Self.agent("opencode", default: true), Self.agent("vibe")]))
        scriptProfiles([["name": "fast", "modelId": "m1", "engine": "vibe"], ["name": "plain", "modelId": "gone"]],
                       default: "fast")
        await model.load()
        XCTAssertEqual(model.profiles.map(\.name), ["fast", "plain"])
        XCTAssertEqual(model.profiles.map(\.agent), ["vibe", "opencode"])
        XCTAssertEqual(model.profiles.map(\.model), ["One", "gone"])
        XCTAssertEqual(model.profiles.map(\.isDefault), [true, false])
    }

    func testAChangeOfTheProfilesReadsThemAgainFirstAndKeepsTheirAgents() async {
        server.on("GET /agents/installed", installed([Self.agent("opencode", default: true)]))
        scriptProfiles([["name": "a", "modelId": "m1", "engine": "vibe"]], default: "a")
        let model = block()
        await model.load()
        // One added elsewhere since.
        scriptProfiles([["name": "a", "modelId": "m1", "engine": "vibe"], ["name": "b", "modelId": "m2"]], default: "a")
        server.on("PUT /agents/profiles", json: ["defaultProfile": NSNull(), "profiles": [["name": "b", "modelId": "m2"]]])
        await model.remove(profile: "a")
        XCTAssertTrue(server.calls("PUT /agents/profiles").first?.body["defaultProfile"] is NSNull)
        XCTAssertEqual(sent, [["name": "b", "modelId": "m2"]])
        XCTAssertEqual(model.profiles.map(\.name), ["b"])
        await model.makeDefault(profile: "b")
        XCTAssertEqual(server.calls("PUT /agents/profiles").last?.body["defaultProfile"] as? String, "b")
        XCTAssertEqual(sent.first { $0["name"] == "a" }?["engine"], "vibe")
    }

    func testAnotherDefaultAgentReadsTheComputersAgain() async {
        server.on("GET /agents/installed", installed([Self.agent("opencode", default: true), Self.agent("vibe")]))
        scriptProfiles([])
        var refreshed = 0
        let model = block(TestPacing().pacing) { refreshed += 1 }
        await model.load()
        server.on("PUT /agents/installed", installed([Self.agent("opencode"), Self.agent("vibe", default: true)]))
        await model.makeDefault(agent: "vibe")
        XCTAssertEqual(server.calls("PUT /agents/installed").first?.body["engine"] as? String, "vibe")
        XCTAssertEqual(model.agents.map(\.isDefault), [false, true])
        await wait("the computers") { refreshed == 1 }
        server.on("PUT /agents/installed", Scripted.problem(504, "computer_did_not_answer"))
        await model.makeDefault(agent: "opencode")
        XCTAssertEqual(model.problem, .unsure)
    }

    func testRefreshedModelsAreCountedAndNameTheProfiles() async {
        server.on("GET /agents/installed", installed([Self.agent("opencode", default: true), Self.agent("vibe")]))
        scriptProfiles([["name": "a", "modelId": "m3"]])
        let model = block()
        await model.load()
        XCTAssertEqual(model.profiles.map(\.model), ["m3"])
        XCTAssertTrue(server.calls("GET /agents/engines/models").allSatisfy { $0.query["refresh"] == nil })
        server.on("GET /agents/engines/models", json: ["items": [["id": "m3", "label": "Three", "efforts": []]]])
        await model.refreshModels(model.agents[0])
        let asked = server.calls("GET /agents/engines/models").last
        XCTAssertEqual(asked?.query["refresh"], "true")
        XCTAssertEqual(asked?.query["engineId"], "opencode")
        XCTAssertEqual(model.refreshed, ["opencode": .models(1)])
        XCTAssertEqual(model.profiles.map(\.model), ["Three"])

        server.on("GET /agents/engines/models", Scripted.problem(504, "computer_did_not_answer"))
        await model.refreshModels(model.agents[0])
        XCTAssertEqual(model.refreshed, [:])
        XCTAssertEqual(model.problem, .unanswered)
        XCTAssertEqual(model.profiles.map(\.model), ["Three"])
    }

    func testOtherSettingsEndWhatTheRefreshSaidAlsoOneStillRunning() async {
        server.on("GET /agents/installed", installed([Self.agent("opencode", default: true)]))
        scriptProfiles([])
        let model = block(TestPacing().pacing)
        await model.load()
        await model.refreshModels(model.agents[0])
        XCTAssertEqual(model.refreshed, ["opencode": .models(2)])
        server.on("PUT /agents/installed/setup", Scripted.problem(409, "computer_offline"))
        await model.use(.own, for: "opencode")
        XCTAssertEqual(model.refreshed, ["opencode": .models(2)], "nothing was changed")
        server.on("PUT /agents/installed/setup", Scripted.problem(504, "computer_did_not_answer"))
        await model.use(.own, for: "opencode")
        XCTAssertEqual(model.refreshed, [:], "it may have changed")

        let gate = DispatchSemaphore(value: 0)
        routes { [server] request in
            if request.route == "/agents/engines/models" { gate.wait() }
            return server.handle(request)
        }
        let agent = model.agents[0]
        let refreshing = Task { await model.refreshModels(agent) }
        await wait("the reading") { model.refreshed["opencode"] == .reading }
        server.on("PUT /agents/installed/setup", installed([Self.agent("opencode", default: true)]))
        await model.use(.own, for: "opencode")
        XCTAssertEqual(model.refreshed, [:])
        gate.signal()
        await refreshing.value
        XCTAssertEqual(model.refreshed, [:])
        XCTAssertNil(model.problem)
    }

    func testASlowReadDoesNotReplaceARefreshedList() async {
        server.on("GET /agents/installed", installed([Self.agent("opencode", default: true)]))
        scriptProfiles([["name": "a", "modelId": "m3"]])
        let gate = DispatchSemaphore(value: 0)
        routes { [server] request in
            guard request.route == "/agents/engines/models" else { return server.handle(request) }
            if request.query["refresh"] == "true" {
                return Scripted.json(["items": [["id": "m3", "label": "Three", "efforts": []]]])
            }
            gate.wait()
            return server.handle(request)
        }
        let model = block()
        let loading = Task { await model.load() }
        await wait("the profiles") { model.hasProfiles }
        await model.refreshModels(model.agents[0])
        XCTAssertEqual(model.profiles.map(\.model), ["Three"])
        gate.signal()
        await loading.value
        XCTAssertEqual(model.profiles.map(\.model), ["Three"])
    }

    func testAStartingAgentIsReadUntilItIsReady() async {
        server.on("GET /agents/installed", installed([Self.agent("goose", "starting")]),
                  installed([Self.agent("goose", "starting")]), installed([Self.agent("goose", default: true)]))
        scriptProfiles([])
        var refreshed = 0
        let model = block(TestPacing().pacing) { refreshed += 1 }
        await model.load()
        XCTAssertTrue(model.starting)
        await model.poll()
        XCTAssertFalse(model.starting)
        XCTAssertEqual(refreshed, 1)
    }

    func testTheSettingsAndToolsOfAnAgentAreReadAndChanged() async {
        var own = Self.agent("vibe")
        own["setup"] = "own"; own["canChangeSetup"] = true; own["tools"] = "missing"
        server.on("GET /agents/installed", installed([Self.agent("opencode", default: true), own]))
        scriptProfiles([])
        let model = block(TestPacing(holds: { $0 >= 4 }).pacing)
        await model.load()
        // An older galopin names neither.
        XCTAssertNil(model.agents[0].setup)
        XCTAssertFalse(model.agents[0].canChangeSetup)
        XCTAssertNil(model.agents[0].tools)
        XCTAssertEqual(model.agents[1].setup?.known, .own)
        XCTAssertEqual(model.agents[1].tools?.known, .missing)
        own["tools"] = "installed"
        server.on("PUT /agents/installed/tools", installed([own]))
        await model.tools(true, for: "vibe")
        XCTAssertEqual(server.calls("PUT /agents/installed/tools").first?.body["install"] as? Bool, true)
        XCTAssertEqual(model.agents.map { $0.tools?.known }, [.installed])
        own["setup"] = "cerea"; own["state"] = "starting"
        server.on("PUT /agents/installed/setup", installed([own]))
        await model.use(.cerea, for: "vibe")
        XCTAssertEqual(server.calls("PUT /agents/installed/setup").first?.body["setup"] as? String, "cerea")
        XCTAssertEqual(server.calls("PUT /agents/installed/setup").first?.body["computerId"] as? String, "c1")
        XCTAssertTrue(model.starting)
    }

    // MARK: The profiles sheet

    func testAProfilesAgentIsKeptAndSentBack() async {
        scriptProfiles([["name": "a", "modelId": "m1", "engine": "vibe"], ["name": "b", "modelId": "m2"],
                        ["name": "c", "modelId": "x", "engine": "goose"]])
        let model = DelegateProfilesModel(context, computer: "c1", several: true)
        await model.load()
        XCTAssertTrue(model.choosesAgent)
        XCTAssertEqual(model.rows.map(\.engine), ["vibe", "opencode", "goose"])
        XCTAssertEqual(model.agentOptions(model.rows[2]).map(\.id), ["opencode", "vibe", "goose"])
        XCTAssertEqual(model.agentOptions(model.rows[2]).last?.running, false)
        // `m1` is the listed `pystino/m1`.
        XCTAssertEqual(model.options(model.rows[0]).map(\.id), ["m1", "pystino/m2"])
        // Its agent isn't running: nothing says its model is not offered.
        XCTAssertEqual(model.options(model.rows[2]), [.init(id: "x", label: "x")])
        server.on("PUT /agents/profiles", json: ["defaultProfile": NSNull(), "profiles": []])
        await model.save()
        XCTAssertEqual(sent.map { $0["engine"] }, ["vibe", "opencode", "goose"])
    }

    func testAnAgentChangedElsewhereIsSaidBeforeItIsReplaced() async {
        scriptProfiles([["name": "a", "modelId": "m1", "engine": "vibe"]])
        let model = DelegateProfilesModel(context, computer: "c1", several: true)
        await model.load()
        scriptProfiles([["name": "a", "modelId": "m1", "engine": "opencode"]])
        await model.save()
        XCTAssertTrue(model.changedThere)
        XCTAssertTrue(server.calls("PUT /agents/profiles").isEmpty)
    }

    func testAnAgentWhoseModelsCannotBeReadIsSaidAndItsProfilesStay() async {
        scriptProfiles([["name": "a", "modelId": "m9", "engine": "vibe"]])
        server.on("GET /agents/engines/models",
                  Scripted.json(["items": [["id": "m1", "label": "One", "efforts": []]]]),
                  Scripted.problem(504, "computer_did_not_answer"))
        let model = DelegateProfilesModel(context, computer: "c1", several: true, edit: .new)
        await model.load()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.unread, ["Mistral Vibe"])
        XCTAssertEqual(model.options(model.rows[0]), [.init(id: "m9", label: "m9")])
        XCTAssertEqual(model.rows.count, 2)
        XCTAssertEqual(model.rows[1].engine, "opencode")
        XCTAssertEqual(model.focus, model.rows[1].id)
    }

    func testAgainstAnOlderServerModelsThatCannotBeReadFailTheSheet() async {
        context.revision = 9
        scriptProfiles([["name": "a", "modelId": "m1"]])
        server.on("GET /agents/engines/models", Scripted.problem(504, "computer_did_not_answer"))
        let model = DelegateProfilesModel(context, computer: "c1")
        await model.load()
        guard case .failed = model.phase else { return XCTFail("\(model.phase)") }
    }

    func testTheProfilesAreShownBeforeTheModelsAreNamed() async {
        server.on("GET /agents/installed", installed([Self.agent("opencode", default: true)]))
        scriptProfiles([["name": "a", "modelId": "m1"]])
        let gate = DispatchSemaphore(value: 0)
        routes { [server] request in
            if request.route == "/agents/engines/models" {
                gate.wait()
                gate.signal()
            }
            return server.handle(request)
        }
        let model = block()
        let loading = Task { await model.load() }
        await wait("the profiles") { model.hasProfiles }
        XCTAssertEqual(model.profiles.map(\.model), ["m1"])
        gate.signal()
        await loading.value
        XCTAssertEqual(model.profiles.map(\.model), ["One"])
    }

    func testAnOlderServerIsSentNoAgentUnlessOneWasRead() async {
        context.revision = 9
        scriptProfiles([["name": "a", "modelId": "m1"], ["name": "b", "modelId": "m2", "engine": "vibe"]])
        let model = DelegateProfilesModel(context, computer: "c1", several: true)
        await model.load()
        server.on("PUT /agents/profiles", json: ["defaultProfile": NSNull(), "profiles": []])
        await model.save()
        XCTAssertNil(sent.first?["engine"])
        XCTAssertEqual(sent.last?["engine"], "vibe")
    }

    // MARK: Hand-over

    func testAForkElsewhereRunsOnThatComputersDefaultWhenItHasNoSuchAgent() async {
        server.on("GET /workspaces", json: ["items": [Any]()])
        server.on("GET /agents/engines", json: Self.two)
        server.on("GET /agents/engines/modes", json: ["items": [Any]()])
        server.on("GET /agents/engines/models", json: ["items": [Any]()])
        let model = ForkModel(context, ref: AgentRef(computer: "c1", agent: "s1"), engine: "acp:goose", folder: "w1",
                              mode: nil, model: nil, upto: nil, canCopy: false)
        await model.choose(computer: "c2")
        XCTAssertEqual(server.calls("GET /agents/engines/modes").last?.query.values.contains("opencode"), true)
    }

    func testAForkElsewhereAgainstAnOlderServerAsksForNoAgents() async {
        context.revision = 9
        server.on("GET /workspaces", json: ["items": [Any]()])
        server.on("GET /agents/engines/modes", json: ["items": [Any]()])
        server.on("GET /agents/engines/models", json: ["items": [Any]()])
        let model = ForkModel(context, ref: AgentRef(computer: "c1", agent: "s1"), engine: "acp:goose", folder: "w1",
                              mode: nil, model: nil, upto: nil, canCopy: false)
        await model.choose(computer: "c2")
        XCTAssertTrue(server.calls("GET /agents/engines").isEmpty)
        XCTAssertEqual(server.calls("GET /agents/engines/modes").last?.query.values.contains("acp:goose"), true)
    }

    // MARK: Schedules

    func testAScheduleStoresTheAgentChosenAndKeepsAStoredOne() async throws {
        let stored = try JSONDecoder().decode(ScheduleTarget.Agent.self, from: Data(
            #"{"computerId":"d1","workspaceId":"w1","sessionMode":"new","engineId":"acp:goose"}"#.utf8))
        XCTAssertEqual(stored.engineId, "acp:goose")
        var draft = ScheduleDraft(kind: .agent)
        draft.computer = "d1"
        draft.workspace = "w1"
        func agent(_ draft: ScheduleDraft) -> JSONValue? {
            guard case .object(let target)? = draft.body["target"], case .object(let agent)? = target["agent"] else { return nil }
            return agent["engineId"]
        }
        XCTAssertNil(agent(draft))
        draft.engine = "acp:vibe"
        XCTAssertEqual(agent(draft), .string("acp:vibe"))
        // Only a new session each run takes one.
        draft.session = "s1"
        XCTAssertNil(agent(draft))
    }

    // MARK: Pairing

    private let origin = "https://cerea.example.org/chat"

    private func command(_ change: (inout AgentPairing) -> Void = { _ in }) -> String {
        var choices = AgentPairing()
        change(&choices)
        return choices.command(server: origin)
    }

    func testThePairingCommandIsTheWebsOwn() {
        XCTAssertEqual(command(), [
            "curl -fsSL 'https://cerea.example.org/chat/galopin/install.sh' | sh -s -- --engine auto &&",
            "~/.local/bin/galopin enroll \\",
            "  --cerea 'https://cerea.example.org/chat' \\",
            "  --engine auto \\",
            "  --default-group &&",
            "~/.local/bin/galopin run",
        ].joined(separator: "\n"))
        var slashed = AgentPairing()
        slashed.install = .goose
        XCTAssertEqual(slashed.command(server: origin + "//"), command { $0.install = .goose })
        XCTAssertTrue(command { $0.install = .goose }.contains("| sh -s -- --engine goose &&"))
        XCTAssertTrue(command { $0.install = .vibe }.contains("| sh -s -- --engine vibe &&"))
        XCTAssertTrue(command { $0.install = .opencode }.contains("| sh -s -- --engine opencode --with-opencode &&"))
        XCTAssertTrue(command { $0.install = .present }.contains("| sh -s -- --engine opencode &&"))
        XCTAssertFalse(command().contains("--with-opencode"))
    }

    func testThePairingFlags() {
        var choices = AgentPairing()
        XCTAssertEqual(choices.flags, ["--engine auto", "--default-group"])
        choices.forceModels = false
        XCTAssertEqual(choices.flags, ["--engine auto", "--default-group", "--allow-opencode-provider"])
        choices.install = .goose
        XCTAssertEqual(choices.flags, ["--engine goose", "--default-group"], "goose has no providers of its own")
        choices = AgentPairing()
        choices.group = "R&D lab"
        choices.workspaceRoots = "/a\n  \n/b"
        choices.fileDeny = "\nx*\ny"
        XCTAssertEqual(choices.flags, ["--engine auto", "--group 'R&D lab'", "--workspace-root '/a'",
                                       "--workspace-root '/b'", "--file-deny 'x*'", "--file-deny 'y'"])
    }

    func testEveryTypedValueReachesEnrollAsOneArgument() {
        var choices = AgentPairing()
        choices.group = "it's \"ours\""
        choices.workspaceRoots = "/home/me/my projects\n/a/$(rm -rf ~)/`x`\n  /a b  "
        choices.fileDeny = "*.pem\nconfig/prod?.yml\n[a-z]*\nit's"
        XCTAssertEqual(Array(choices.flags.dropFirst()), [
            #"--group 'it'"'"'s "ours"'"#,
            "--workspace-root '/home/me/my projects'", "--workspace-root '/a/$(rm -rf ~)/`x`'", "--workspace-root '/a b'",
            "--file-deny '*.pem'", "--file-deny 'config/prod?.yml'", "--file-deny '[a-z]*'",
            #"--file-deny 'it'"'"'s'"#,
        ])
    }

    func testNoFlagForWhatPairingAlwaysTurnsOn() {
        var choices = AgentPairing()
        choices.forceModels = false
        choices.group = "g"
        choices.workspaceRoots = "/a"
        choices.fileDeny = "x"
        let text = choices.command(server: origin)
        for flag in ["--no-terminal", "--max-terminals", "--allow-terminal", "--no-command-shell", "--no-agent-tools",
                     "--no-background-subagents", "--no-vibe-search", "--allow-project-config", "--no-default-file-deny"] {
            XCTAssertFalse(text.contains(flag), flag)
        }
    }

    func testAdvancedCountsWhatDiffers() {
        var choices = AgentPairing()
        choices.install = .vibe
        choices.workspaceRoots = " \n"
        XCTAssertEqual(choices.advancedChanged([]), 0)
        choices.group = "g"
        choices.forceModels = false
        choices.workspaceRoots = "/a"
        choices.fileDeny = "x"
        XCTAssertEqual(choices.advancedChanged([]), 4)
        // A group that had to be chosen is outside "Advanced".
        XCTAssertEqual(choices.advancedChanged([BillingGroup(id: "g"), BillingGroup(id: "h")]), 3)
        XCTAssertTrue(AgentPairing.groupMustBeChosen([BillingGroup(id: "g"), BillingGroup(id: "h")], group: ""))
        XCTAssertFalse(AgentPairing.groupMustBeChosen([BillingGroup(id: "g", isDefault: true), BillingGroup(id: "h")], group: ""))
        XCTAssertFalse(AgentPairing.groupMustBeChosen([BillingGroup(id: "g")], group: ""))
    }

    func testTheCodeIsAVariableOfTheEnrollStepAlone() {
        let text = AgentPairing().command(server: origin, code: "a'b")
        XCTAssertTrue(text.contains(#" &&"# + "\n" + #"GALOPIN_PAIR_CODE='a'"'"'b' \"# + "\n~/.local/bin/galopin enroll"), text)
        XCTAssertEqual(text.components(separatedBy: "GALOPIN_PAIR_CODE").count, 2)
    }

    private static func computer(_ id: String, pending: Bool = false) -> [String: Any] {
        ["id": id, "name": id, "online": true, "pending": pending, "agents": ["used": true]]
    }

    func testAComputerPairedSinceTheSheetOpenedIsNoticed() async {
        server.on("GET /computers", Scripted.problem(404, "not_found"),
                  Scripted.json(["items": [Self.computer("old")]]),
                  Scripted.json(["items": [Self.computer("old"), Self.computer("new", pending: true)]]),
                  Scripted.json(["items": [Self.computer("old"), Self.computer("new")]]))
        let model = PairingModel(context, pacing: TestPacing().pacing)
        // The first answer there is gives what was there already.
        for _ in 0..<3 {
            await model.look()
            XCTAssertFalse(model.arrived)
        }
        await model.look()
        XCTAssertTrue(model.arrived)
    }

    func testNoCommandUntilTheGroupsAreReadAndOneIsChosen() async {
        server.on("GET /billing-accounts", json: ["items": [["id": "a", "name": "A"], ["id": "b", "name": "B"]]])
        server.on("POST /computers/pairing-code", json: ["code": "once"])
        let model = PairingModel(context, pacing: TestPacing().pacing)
        XCTAssertNil(model.command(server: origin))
        await model.readGroups()
        XCTAssertTrue(model.needsGroup)
        XCTAssertNil(model.command(server: origin))
        model.choices.group = "b"
        await model.renew()
        XCTAssertEqual(model.code, "once")
        XCTAssertTrue(model.command(server: origin)?.contains("GALOPIN_PAIR_CODE='once'") == true)
        // Not asked for again before its time.
        await model.renew()
        XCTAssertEqual(server.calls("POST /computers/pairing-code").count, 1)
    }

    func testModelsOutsidePystinoAreKeptOnlyWhereTheyAreAllowed() async {
        let model = PairingModel(context, pacing: TestPacing().pacing)
        await model.readGroups()
        model.choices.forceModels = false
        // An older server says nothing.
        XCTAssertFalse(model.modelsForced)
        XCTAssertTrue(model.command(server: origin)?.contains("--allow-opencode-provider") == true)
        context.features["agentOwnModels"] = true
        XCTAssertTrue(model.command(server: origin)?.contains("--allow-opencode-provider") == true)
        context.features["agentOwnModels"] = false
        XCTAssertTrue(model.modelsForced)
        XCTAssertTrue(model.command(server: origin)?.contains("--allow-opencode-provider") == false)
        XCTAssertEqual(model.effective.advancedChanged(model.groups), 0)
    }

    func testOnlyAnAdministratorGetsTheWayToAllowThem() {
        XCTAssertNil(context.ownModelsPage)
        context.webPages = Me.WebPages(administration: URL(string: "https://chat.example.org/chat/admin"))
        XCTAssertEqual(context.ownModelsPage?.absoluteString, "https://chat.example.org/chat/admin/agents#own-models")
    }

    func testGroupsAndACodeThatCannotBeReadStillGiveACommand() async {
        let model = PairingModel(context, pacing: TestPacing().pacing)
        await model.readGroups()
        await model.renew()
        XCTAssertNil(model.code)
        XCTAssertTrue(model.command(server: origin)?.contains("--default-group") == true)
    }
}

/// New Coding Session on a computer with several agents.
@MainActor
final class SeveralAgentsStartTests: AgentsEngineCase {
    func testAProfileChoosesItsAgentAndItsModel() async throws {
        var computer = FakeAgents.computer("c1", "Laptop")
        computer["agents"] = ["used": true, "detail": [
            "capabilities": ["agents": true, "delegateProfiles": true],
            "engines": [["id": "opencode", "engine": "opencode"], ["id": "acp:vibe", "engine": "vibe"]],
        ] as [String: Any]] as [String: Any]
        agents.computers = [computer]
        agents.engines = [["id": "opencode", "engine": "opencode", "default": true],
                          ["id": "acp:vibe", "engine": "vibe", "default": false]]
        agents.other = { route, _, _ in
            route == "GET /agents/profiles"
                ? .json(#"{"defaultProfile":null,"profiles":[{"name":"fast","modelId":"m1","engine":"vibe"}]}"#) : nil
        }
        // Signed in again, so that the server's revision is read anew.
        fake.set { $0.revision = CereaClient.severalAgentsRevision }
        let clock = clock
        session = try SignInSession(server: fake.address, store: TokenStore(directory: dir + "/sign-in"),
                                    now: { clock.now }, sleep: { clock.sleep($0) })
        client = CereaClient(session: session)
        serve(); make()
        await until { $0.sessions.count == 1 }
        engine.beginStart(computer: nil, folder: nil)
        await until { $0.start?.loading == false && $0.start?.engine != nil }
        XCTAssertEqual(engine.state.start?.engine, "opencode", "the computer's default")
        XCTAssertEqual(engine.state.start?.engines.map(\.name), ["opencode", "Mistral Vibe"])
        XCTAssertEqual(engine.state.start?.profiles.map(\.name), ["fast"])
        engine.updateStart { $0.profile = "fast" }
        await until { $0.start?.loading == false }
        XCTAssertEqual(engine.state.start?.engine, "acp:vibe")
        XCTAssertEqual(engine.state.start?.model, "m1")
        XCTAssertEqual(engine.state.start?.severalAgents, true)
        XCTAssertEqual(agents.calls("GET /agents/profiles").count, 1, "read once for the computer")
        engine.start("Add tests")
        await until { $0.start == nil && $0.open != nil }
        let body = agents.calls("POST /agents")[0].body
        XCTAssertEqual(body["engineId"] as? String, "acp:vibe")
        XCTAssertEqual(body["modelId"] as? String, "m1")
    }
}
#endif
