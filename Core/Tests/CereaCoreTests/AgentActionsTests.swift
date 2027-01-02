#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

/// The session actions of one call each.
@MainActor
final class AgentActionsTests: AgentsEngineCase {
    private var repository = true

    private func ready() async {
        agents.edit { fake in
            var computer = FakeAgents.computer("c1", "Laptop")
            computer["agents"] = ["used": true, "detail": [
                "capabilities": ["files": true, "terminal": true, "git": false, "fileUpload": true],
                "policy": ["fileWrite": "denied"],
                "engines": [["id": "claude", "capabilities": ["compact": true, "revert": true, "revertFiles": true]]],
            ]]
            fake.computers = [computer]
            fake.folders["c1"] = [["id": "w1", "name": "code", "path": "/home/ada/code", "isGitRepo": self.repository]]
            fake.other = { route, _, _ in
                ["POST /agents/compact", "POST /agents/revert"].contains(route) ? .init(status: 204) : nil
            }
        }
        serve()
        make()
        await openSession()
    }

    func testAbilitiesComeFromTheComputerAndItsOwner() async {
        await ready()
        let computer = engine.state.computers[0]
        XCTAssertFalse(computer.abilities.git)
        XCTAssertFalse(computer.abilities.write)
        XCTAssertFalse(computer.abilities.upload)
        XCTAssertTrue(computer.abilities.files)
        // Not named by the computer: it can't.
        XCTAssertFalse(computer.abilities.search)
        XCTAssertFalse(computer.abilities.download)
        XCTAssertEqual(engine.state.open?.abilities,
                       SessionAbilities(compact: true, undo: true, restoresFiles: true, redo: true))
    }

    func testUndoRestoresFilesOnlyInARepository() async {
        repository = false
        await ready()
        XCTAssertEqual(engine.state.open?.abilities,
                       SessionAbilities(compact: true, undo: true, restoresFiles: false, redo: true))
    }

    func testOpeningTheModelMenuReadsTheModelsAgainAndKeepsThemWhenThatFails() async {
        let route = "GET /agents/engines/models"
        await ready()
        await until("models") { $0.open?.models.map(\.id) == ["m1", "m2"] }
        let before = agents.calls(route).count
        agents.edit {
            $0.models = [["id": "m3", "label": "Three", "efforts": []]]
            $0.fail[route] = .init(status: 504, code: "computer_did_not_answer")
        }
        engine.reloadModels(ref)
        await wait("the failed read") { agents.calls(route).count > before }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(engine.state.open?.models.map(\.id), ["m1", "m2"])
        agents.edit { $0.fail[route] = nil }
        // A first one may still be read: then nothing is asked.
        for _ in 0..<200 where engine.state.open?.models.map(\.id) != ["m3"] {
            engine.reloadModels(ref)
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(engine.state.open?.models.map(\.id), ["m3"])
        XCTAssertNil(agents.calls(route).last?.query["refresh"])
        XCTAssertNil(engine.state.notice)
    }

    func testAChosenModeIsSent() async {
        await ready()
        await until("modes") { $0.open?.modes.isEmpty == false }
        engine.setMode("code", of: ref)
        await wait("the change") { self.agents.calls("PATCH /agents").contains { $0.body["mode"] as? String == "code" } }
    }

    func testStopAndSendStopsBeforeItSends() async {
        await ready()
        XCTAssertTrue(engine.stopAndSend("go on", to: ref))
        await wait("the send") { !self.sends.isEmpty }
        XCTAssertEqual(agents.calls("POST /agents/stop").count, 1)
    }

    func testARefusedStopSendsNothing() async {
        await ready()
        agents.edit { $0.fail["POST /agents/stop"] = .init(status: 409, code: "computer_offline") }
        XCTAssertTrue(engine.stopAndSend("go on", to: ref))
        await until("the notice") { $0.notice?.what == .stop }
        XCTAssertTrue(sends.isEmpty)
        XCTAssertEqual(returned, [UnsentText(chatID: ref.draftKey, text: "go on")])
    }

    func testUndoTakesBackAndTheNextMessageEndsThat() async {
        await ready()
        engine.undo("m-1", of: ref)
        await until("undone") { $0.open?.undone == true }
        XCTAssertEqual(agents.calls("POST /agents/revert").first?.body["messageId"] as? String, "m-1")
        await until("read anew") { $0.open?.phase == .ready }
        XCTAssertTrue(engine.send("again", to: ref))
        await until("no more") { $0.open?.undone == false }
    }

    // MARK: Open in a terminal

    private func refused(force: Bool = true) -> FakeAgents.Answer {
        .init(status: 409, code: "open_elsewhere", details: ["force": force, "agent": "goose"])
    }

    func testASessionOpenInATerminalIsAskedAboutAndGoesOnWithEverythingInOrder() async {
        await ready()
        agents.edit { $0.fail["POST /agents/messages"] = self.refused() }
        XCTAssertTrue(engine.send("one", to: ref))
        await until("the question") { $0.open?.elsewhere == AgentElsewhere(agent: "goose", canContinue: true) }
        XCTAssertNil(engine.state.notice)
        // What is sent meanwhile waits too, and is not asked of the computer.
        XCTAssertTrue(engine.send("two", to: ref))
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(sends.count, 1)
        XCTAssertNil(sends[0].body["force"])
        engine.continueHere(ref)
        await wait("both") { self.sends.count == 3 }
        XCTAssertEqual(sends.dropFirst().map { $0.body["text"] as? String }, ["one", "two"])
        XCTAssertEqual(sends.dropFirst().map { $0.body["force"] as? Bool }, [true, true])
        XCTAssertNil(engine.state.open?.elsewhere)
    }

    func testWhatIsNotSentElsewhereIsTheDraftAgainWithItsFiles() async throws {
        await ready()
        try await attachNotes()
        agents.edit { $0.fail["POST /agents/messages"] = self.refused(force: false) }
        XCTAssertTrue(engine.send("one", to: ref))
        await until("the question") { $0.open?.elsewhere?.canContinue == false }
        // A locked one can't be forced.
        engine.continueHere(ref)
        XCTAssertEqual(sends.count, 1)
        XCTAssertEqual(engine.dropElsewhere(ref), "one")
        await until("nothing waits") { $0.open?.elsewhere == nil }
        XCTAssertEqual(engine.state.open?.messages, [])
        XCTAssertEqual(engine.state.open?.attachments.count, 1)
        XCTAssertNil(engine.dropElsewhere(ref))
        XCTAssertEqual(sends.count, 1)
    }

    func testWhatIsRefusedAfterTheUserLeftIsADraftAgainAndSaid() async {
        await ready()
        agents.edit { $0.fail["POST /agents/messages"] = self.refused() }
        XCTAssertTrue(engine.send("one", to: ref))
        XCTAssertTrue(engine.send("two", to: ref))
        engine.open(nil, in: .window)
        await until("the notice") { $0.notice?.problem == .openInTerminal }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(sends.count, 1, "the second does not go without the first")
        XCTAssertEqual(returned, [UnsentText(chatID: ref.draftKey, text: "one\n\ntwo")])
        engine.open(ref, in: .window)
        XCTAssertNil(engine.state.open?.elsewhere)
    }

    func testLeavingTheQuestionIsCancel() async {
        await ready()
        agents.edit { $0.fail["POST /agents/messages"] = self.refused() }
        XCTAssertTrue(engine.send("one", to: ref))
        await until("the question") { $0.open?.elsewhere != nil }
        engine.open(nil, in: .window)
        XCTAssertEqual(returned, [UnsentText(chatID: ref.draftKey, text: "one")])
        engine.open(ref, in: .window)
        XCTAssertNil(engine.state.open?.elsewhere)
        XCTAssertEqual(sends.count, 1)
    }

    func testCompactingAsksTheSame() async {
        await ready()
        agents.edit { $0.fail["POST /agents/compact"] = self.refused() }
        engine.compact(ref)
        await until("the question") { $0.open?.elsewhere != nil }
        engine.continueHere(ref)
        await wait("the second") { self.agents.calls("POST /agents/compact").count == 2 }
        XCTAssertEqual(agents.calls("POST /agents/compact").map { $0.body["force"] as? Bool }, [nil, true])
        await until("no question") { $0.open?.elsewhere == nil }
        XCTAssertNil(engine.state.notice)
    }

    func testALockedSessionSaysSoAndIsReadAgain() async {
        await ready()
        var served: ((FakeCerea.Request) -> FakeCerea.Reply?)?
        fake.set { state in
            let others = state.routes
            served = others
            state.routes = { r in
                r.route == "/agents/events"
                    ? .json(#"{"code":"open_elsewhere","details":{"force":false,"agent":"vibe"}}"#, status: 409) : others?(r)
            }
        }
        engine.open(nil, in: .window)
        engine.open(ref, in: .window)
        await until("locked") { $0.open?.locked == true }
        XCTAssertEqual(engine.state.open?.phase, .failed)
        XCTAssertEqual(engine.state.open?.messages, [])
        XCTAssertEqual(engine.state.open?.link, .live, "the computer answered")
        fake.set { $0.routes = served }
        engine.open(ref, in: .window)
        await until("read") { $0.open?.phase == .ready && $0.open?.locked == false }
    }

    func testPlanIsOfferedUnlessTheComputerSaysItCannotBeKept() async {
        await ready()
        XCTAssertEqual(engine.state.open?.abilities.plan, true)
        XCTAssertEqual(AgentPermissions.offered(plan: false, current: .ask), [.ask, .auto, .allow])
        XCTAssertEqual(AgentPermissions.offered(plan: false, current: .plan), AgentPermissions.allCases)
    }

    func testCompactionThatFailsIsSaid() async {
        await ready()
        agents.edit { $0.fail["POST /agents/compact"] = .init(status: 409, code: "not_supported_by_computer") }
        engine.compact(ref)
        await until("the notice") { $0.notice == AgentsNotice(id: $0.notice?.id ?? 0, what: .compact, problem: .notSupported) }
    }

    func testCommandsAreReadOnce() async {
        await ready()
        agents.edit { $0.commands = [["name": "review", "description": "Reviews the change"]] }
        engine.loadCommands(ref)
        engine.loadCommands(ref)
        await until("the commands") { $0.open?.commands == [AgentSlash(name: "review", detail: "Reviews the change")] }
        XCTAssertEqual(agents.calls("GET /agents/commands").count, 1)
    }
}
#endif
#if os(macOS) || os(Linux)
/// Messages of files alone, and files that are sent again.
@MainActor
final class AgentFilesTests: AgentsEngineCase {
    private nonisolated static let first = String(repeating: "a", count: 64)
    private nonisolated static let second = String(repeating: "b", count: 64)

    private static func file(_ id: String?, withheld: Bool = false) -> [String: Any] {
        var out: [String: Any] = ["name": "notes.txt", "mime": "text/plain", "size": 5]
        if let id { out["fileId"] = id }
        if withheld { out["withheld"] = ["rule": "secrets"] }
        return out
    }

    /// A message of the user's with these files and, when empty, no part.
    private static func sent(_ id: String, _ text: String = "", files: [[String: Any]]) -> [String: Any] {
        var out = Frames.user(id, text)
        if text.isEmpty { out["parts"] = [Any]() }
        out["files"] = files
        return out
    }

    /// `content`: what reading a file answers.
    private func open(revision: Int = 10, _ messages: [[String: Any]] = [], content: Int = 200,
                      body: Data = Data("notes".utf8), revert: Int = 204) async throws {
        agents.edit { fake in
            fake.uploads = true
            fake.other = { route, _, _ in
                switch route {
                case "GET /agents/attachments/content":
                    if content == 200 { return FakeCerea.Reply(body: body) }
                    return FakeCerea.Reply.json(#"{"code":"not_found"}"#, status: content)
                case "POST /agents/revert":
                    if revert == 204 { return FakeCerea.Reply.json("", status: revert) }
                    return FakeCerea.Reply.json(#"{"code":"forbidden"}"#, status: revert)
                default: return nil
                }
            }
        }
        try serverRevision(revision)
        let held = messages
        agents.edit { $0.messages = held }
        serve(); make()
        await openSession(messages)
        if revision >= 10 { await until("the revision") { $0.open?.filesAlone == true } }
    }

    private var reverts: Int { agents.calls("POST /agents/revert").count }

    private var againFolders: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? [])
            .filter { $0.hasPrefix("cerea-again-") }
    }

    private var cancelled: [String] { agents.calls("DELETE /uploads").compactMap { $0.body["id"] as? String } }

    private func uploads(_ i: Int) -> [String] { sends[i].body["uploads"] as? [String] ?? [] }

    /// Holds a route until the returned closure is called.
    private func hold(_ route: String) -> () -> Void {
        let gate = DispatchSemaphore(value: 0)
        agents.edit { $0.gates[route] = gate }
        return { gate.signal() }
    }

    private var notSent: String? {
        engine.state.open?.messages.first { $0.blocks.contains { if case .notSent = $0 { true } else { false } } }?.id
    }

    private var turn: [[String: Any]] { [Self.sent("u1", "Look", files: [Self.file(Self.first)])] }

    func testWhatIsSentWhileTryingAgainGoesAfterIt() async throws {
        try await open(turn)
        let release = hold("GET /agents/attachments/content")
        engine.tryAgain("u1", text: "Look", of: ref)
        XCTAssertEqual(engine.state.open?.attachments.count, 0)
        await until("preparing") { $0.notice?.problem == .preparing }
        XCTAssertTrue(engine.send("Next", to: ref))
        release()
        await wait("both sent") { sends.count == 2 }
        XCTAssertEqual(sends.map { $0.body["text"] as? String }, ["Look", "Next"])
        XCTAssertEqual(agents.order("POST /agents/revert", "POST /agents/messages"),
                       ["POST /agents/revert", "POST /agents/messages", "POST /agents/messages"])
    }

    func testTheSameWithoutFiles() async throws {
        try await open([Frames.user("u1", "Once")])
        let release = hold("GET /agents/messages")
        engine.tryAgain("u1", text: "Once", of: ref)
        XCTAssertTrue(engine.send("Next", to: ref))
        release()
        await wait("both sent") { sends.count == 2 }
        XCTAssertEqual(sends.map { $0.body["text"] as? String }, ["Once", "Next"])
    }

    func testARetryWaitsToo() async throws {
        try await open([Frames.user("u1", "Once")])
        agents.edit { $0.fail["POST /agents/messages"] = .init(status: 409, code: "computer_offline") }
        XCTAssertTrue(engine.send("Failed", to: ref))
        await until("not sent") { _ in notSent != nil }
        let id = try XCTUnwrap(notSent)
        let release = hold("GET /agents/messages")
        engine.tryAgain("u1", text: "Once", of: ref)
        engine.retry(id, of: ref)
        release()
        await wait("sent") { sends.count == 3 }
        XCTAssertEqual(sends.map { $0.body["text"] as? String }, ["Failed", "Once", "Failed"])
    }

    func testStopAndSendUndoAndASecondClickAreRefusedWhileTryingAgain() async throws {
        try await open(turn)
        try await attachNotes()
        let release = hold("GET /agents/attachments/content")
        engine.tryAgain("u1", text: "Look", of: ref)
        engine.tryAgain("u1", text: "Look", of: ref)
        XCTAssertFalse(engine.stopAndSend("Next", to: ref))
        engine.undo("u1", of: ref)
        await until("said") { $0.notice?.problem == .trying }
        XCTAssertEqual(engine.state.open?.attachments.count, 1)
        release()
        await wait("sent") { sends.count == 1 }
        XCTAssertEqual(reverts, 1)
        XCTAssertTrue(agents.calls("POST /agents/stop").isEmpty)
        XCTAssertEqual(agents.calls("GET /agents/attachments/content").count, 1)
    }

    func testANewerMessageOnTheServerLeavesTheTurn() async throws {
        try await open(turn)
        agents.edit { $0.messages.append(Frames.user("u2", "From elsewhere")) }
        engine.tryAgain("u1", text: "Look", of: ref)
        await until { $0.notice?.problem == .wentOn }
        await wait("cancelled") { cancelled == ["up1"] }
        XCTAssertEqual(reverts, 0)
        XCTAssertTrue(sends.isEmpty)
    }

    func testAReadThatFailsLeavesTheTurn() async throws {
        try await open([Frames.user("u1", "Once")])
        agents.edit { $0.fail["GET /agents/messages"] = .init(status: 409, code: "computer_offline") }
        engine.tryAgain("u1", text: "Once", of: ref)
        await until { $0.notice?.problem == .computerOffline }
        XCTAssertEqual(reverts, 0)
        XCTAssertTrue(sends.isEmpty)
    }

    func testAMessageThatIsNotThereIsNotTakenBack() async throws {
        try await open([Frames.user("u1", "Once")])
        engine.tryAgain("u9", text: "Once", of: ref)
        await until { $0.notice?.problem == .wentOn }
        XCTAssertEqual(reverts, 0)
        XCTAssertTrue(sends.isEmpty)
    }

    func testAnUploadThatFailsAfterItWasMadeIsCancelled() async throws {
        try await open(turn)
        agents.edit { $0.uploadState = "failed" }
        engine.tryAgain("u1", text: "Look", of: ref)
        await until { $0.notice?.problem == .uploadFailed }
        await wait("cancelled") { cancelled.contains("up1") }
        XCTAssertEqual(reverts, 0)
        XCTAssertEqual(againFolders, [])
    }

    func testAnOldServerTriesAgainWithFilesWhereThereIsText() async throws {
        try await open(revision: 9, turn)
        engine.tryAgain("u1", text: "Look", of: ref)
        await wait("sent") { sends.count == 1 }
        XCTAssertEqual(sends[0].body["text"] as? String, "Look")
        XCTAssertEqual(uploads(0), ["up1"])
    }

    func testStopAndSendTakesTheFilesAtOnceAndOnce() async throws {
        try await open()
        try await attachNotes()
        let release = hold("POST /agents/stop")
        XCTAssertTrue(engine.stopAndSend("", to: ref))
        await until("out of the box") { $0.open?.attachments.isEmpty == true }
        XCTAssertFalse(engine.stopAndSend("again", to: ref))
        // Added since, and not ready: it does not hold up the send.
        engine.attach([URL(fileURLWithPath: dir + "/missing")], temporary: false, to: ref)
        release()
        await wait("sent") { sends.count == 1 }
        XCTAssertEqual(uploads(0), ["up1"])
        XCTAssertEqual(engine.state.open?.attachments.map(\.name), ["missing"])
    }

    func testWhatIsSentWhileStoppingGoesAfterTheHeldMessage() async throws {
        try await open()
        let release = hold("POST /agents/stop")
        XCTAssertTrue(engine.stopAndSend("First", to: ref))
        XCTAssertTrue(engine.send("Second", to: ref))
        release()
        await wait("both sent") { sends.count == 2 }
        XCTAssertEqual(sends.map { $0.body["text"] as? String }, ["First", "Second"])
        XCTAssertEqual(agents.order("POST /agents/stop", "POST /agents/messages"),
                       ["POST /agents/stop", "POST /agents/messages", "POST /agents/messages"])
    }

    func testASignInAgainDoesNotCallKeptFilesLost() async throws {
        try await open()
        try await attachNotes()
        agents.edit { $0.fail["POST /agents/stop"] = .init(status: 409, code: "computer_offline") }
        XCTAssertTrue(engine.stopAndSend("", to: ref))
        await until("back in the box") { $0.notice?.what == .stop && $0.open?.attachments.count == 1 }
        engine.setAccount(AgentsAccount(client: client, key: "server\nada"))
        XCTAssertEqual(lost, 0)
        engine.setAccount(nil)
        make()
        XCTAssertEqual(lost, 1)
    }

    func testARefusedStopPutsTheFilesBackBeforeWhatWasAdded() async throws {
        try await open()
        try await attachNotes()
        agents.edit { $0.fail["POST /agents/stop"] = .init(status: 409, code: "computer_offline") }
        let release = hold("POST /agents/stop")
        XCTAssertTrue(engine.stopAndSend("Instead", to: ref))
        engine.attach([URL(fileURLWithPath: dir + "/missing")], temporary: false, to: ref)
        release()
        await until("back") { $0.open?.attachments.map(\.name) == ["notes.txt", "missing"] }
        XCTAssertEqual(returned, [UnsentText(chatID: ref.draftKey, text: "Instead")])
        XCTAssertTrue(sends.isEmpty)
    }

    func testAStopAfterWhichNothingCanBeSentGivesAllBack() async throws {
        try await open()
        try await attachNotes()
        let release = hold("POST /agents/stop")
        XCTAssertTrue(engine.stopAndSend("Instead", to: ref))
        engine.space?.views[ref]?.gone = true
        release()
        await until("said") { $0.notice?.what == .send }
        XCTAssertEqual(engine.state.open?.attachments.map(\.name), ["notes.txt"])
        XCTAssertEqual(returned, [UnsentText(chatID: ref.draftKey, text: "Instead")])
        XCTAssertTrue(sends.isEmpty)
    }

    func testFilesAloneThatDidNotGoAreSaidToBeLostAtTheNextSignIn() async throws {
        try await open()
        try await attachNotes()
        agents.edit { $0.fail["POST /agents/messages"] = .init(status: 409, code: "computer_offline") }
        XCTAssertTrue(engine.send("", to: ref))
        await until("not sent") { _ in notSent != nil }
        engine.setAccount(nil)
        await wait("cancelled") { cancelled == ["up1"] }
        XCTAssertEqual(lost, 0)
        make()
        XCTAssertEqual(lost, 1)
        engine.setAccount(nil)
        make()
        XCTAssertEqual(lost, 1)
    }

    func testFilesAloneThatWentAreNotSaidToBeLost() async throws {
        try await open()
        try await attachNotes()
        XCTAssertTrue(engine.send("", to: ref))
        await wait("sent") { sends.count == 1 }
        await wait("noted") { preferences.string("agents.filesNotKept") == nil }
        engine.setAccount(nil)
        make()
        XCTAssertEqual(lost, 0)
    }

    func testAnUnsureTakeBackPutsTheFilesInTheBoxAndSignOutSaysSo() async throws {
        try await open(turn, revert: 500)
        engine.tryAgain("u1", text: "Look", of: ref)
        await until("in the box") { $0.open?.attachments.count == 1 }
        XCTAssertEqual(returned, [UnsentText(chatID: ref.draftKey, text: "Look")])
        engine.setAccount(nil)
        await wait("cancelled") { cancelled == ["up1"] }
        make()
        XCTAssertEqual(lost, 1)
    }

    func testWithdrawingAnUnsentMessageGivesItsFilesBack() async throws {
        try await open()
        try await attachNotes()
        agents.edit { $0.fail["POST /agents/messages"] = .init(status: 409, code: "computer_offline") }
        XCTAssertTrue(engine.send("With words", to: ref))
        await until("not sent") { _ in notSent != nil }
        engine.withdraw(try XCTUnwrap(notSent), of: ref)
        await until("back in the box") { $0.open?.attachments.count == 1 }
        XCTAssertTrue(returned.isEmpty)
    }

    func testCopiesLeftByAQuitAreSweptAtStart() throws {
        let left = URL(fileURLWithPath: dir).appendingPathComponent("cerea-again-left", isDirectory: true)
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: false)
        MacPreview.sweep(URL(fileURLWithPath: dir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: left.path))
    }

    func testAnOldServerGetsNoMessageOfFilesAlone() async throws {
        try await open(revision: 9)
        try await attachNotes()
        XCTAssertFalse(engine.send("", to: ref))
        XCTAssertFalse(engine.stopAndSend("", to: ref))
        XCTAssertTrue(sends.isEmpty)
        XCTAssertTrue(agents.calls("POST /agents/stop").isEmpty)
        XCTAssertEqual(engine.state.open?.attachments.count, 1)
    }

    func testNothingAtAllIsNoMessage() async throws {
        try await open()
        XCTAssertFalse(engine.send("  ", to: ref))
        XCTAssertFalse(engine.stopAndSend("", to: ref))
    }

    func testFilesAloneGoWithoutText() async throws {
        try await open()
        try await attachNotes()
        XCTAssertTrue(engine.send(" \n", to: ref))
        await wait("sent") { sends.count == 1 }
        XCTAssertNil(sends[0].body["text"])
        XCTAssertEqual(sends[0].body["uploads"] as? [String], ["up1"])
        XCTAssertEqual(engine.state.open?.attachments.count, 0)
        XCTAssertTrue(returned.isEmpty)
    }

    func testStopAndSendTakesFilesAlone() async throws {
        try await open()
        try await attachNotes()
        XCTAssertTrue(engine.stopAndSend("", to: ref))
        await wait("sent") { sends.count == 1 }
        XCTAssertEqual(agents.calls("POST /agents/stop").count, 1)
        XCTAssertNil(sends[0].body["text"])
        XCTAssertTrue(returned.isEmpty)
    }

    func testFilesOfAnUnsentMessageWithoutWordsGoBackToTheBox() async throws {
        try await open()
        try await attachNotes()
        agents.edit { $0.fail["POST /agents/messages"] = .init(status: 409, code: "computer_offline") }
        XCTAssertTrue(engine.send("", to: ref))
        await until("not sent") { state in
            state.open?.messages.contains { $0.blocks.contains { if case .notSent = $0 { true } else { false } } } == true
        }
        XCTAssertTrue(engine.unsentTexts().isEmpty)
        let id = try XCTUnwrap(sends[0].body["messageId"] as? String)
        engine.withdraw(id, of: ref)
        await until("back in the box") { $0.open?.attachments.count == 1 }
        XCTAssertTrue(returned.isEmpty)
    }

    func testTheTranscriptShowsFilesWithoutWordsAndHidesNothing() async throws {
        try await open([Self.sent("u1", files: [Self.file(Self.first)]), Self.sent("u2", files: [])])
        let messages = try XCTUnwrap(engine.state.open?.messages)
        XCTAssertEqual(messages.map(\.id), ["u1"])
        XCTAssertEqual(messages.first?.blocks.count, 1)
        guard case .files(let files)? = messages.first?.blocks.first else { return XCTFail("no files") }
        XCTAssertEqual(files.map(\.name), ["notes.txt"])
    }

    func testTryingAgainUploadsTheFilesBeforeTheTurnIsTakenBack() async throws {
        try await open([Self.sent("u1", files: [Self.file(Self.first)])])
        try await attachNotes()
        let before = agents.order("POST /uploads").count
        engine.tryAgain("u1", text: "", of: ref)
        await wait("sent") { sends.count == 1 }
        XCTAssertEqual(agents.calls("GET /agents/attachments/content").first?.query["fileId"], Self.first)
        XCTAssertEqual(agents.order("GET /agents/attachments/content", "POST /uploads", "POST /agents/revert",
                                    "POST /agents/messages").dropFirst(before),
                       ["GET /agents/attachments/content", "POST /uploads", "POST /agents/revert",
                        "POST /agents/messages"])
        XCTAssertNil(sends[0].body["text"])
        // Not the box's file, which is `up1`.
        XCTAssertEqual(sends[0].body["uploads"] as? [String], ["up2"])
        XCTAssertEqual(engine.state.open?.attachments.count, 1)
        XCTAssertTrue(returned.isEmpty)
        XCTAssertEqual(againFolders, [])
    }

    /// What was sent can be opened from its message, as on the web.
    func testSentFilesOpenAndPicturesAreFetchedOnce() async throws {
        var picture = Self.file(Self.second), held = Self.file(String(repeating: "c", count: 64), withheld: true)
        picture["mime"] = "image/png"
        held["name"] = "held.txt"
        try await open([Self.sent("u1", files: [Self.file(Self.first), picture, held, Self.file(nil)])])
        func sent() -> (images: [LiveFile], files: [LiveFile]) {
            var out: (images: [LiveFile], files: [LiveFile]) = ([], [])
            for block in engine.state.open?.messages.first?.blocks ?? [] {
                if case .images(let files) = block { out.images += files }
                if case .files(let files) = block { out.files += files }
            }
            return out
        }
        XCTAssertEqual(sent().files.map(\.opens), [true, false, false])
        XCTAssertEqual(sent().files.first?.sent, SessionFile(session: ref, fileID: Self.first))
        await wait("the picture") { sent().images.first?.thumbnail == Data("notes".utf8) }
        XCTAssertEqual(sent().images.map(\.opens), [true])
        XCTAssertEqual(agents.calls("GET /agents/attachments/content").map { $0.query["fileId"] }, [Self.second])
    }

    /// More pictures than are kept at once: each is fetched once all the same.
    func testManyLargePicturesAreNotFetchedOverAndOver() async throws {
        let files = (0..<5).map { at -> [String: Any] in
            var file = Self.file(String(repeating: String(at), count: 64))
            file["mime"] = "image/png"
            return file
        }
        try await open([Self.sent("u1", files: files)], body: Data(count: 8 << 20))
        await wait("all") { agents.calls("GET /agents/attachments/content").count == 5 }
        for _ in 0..<10 {
            try await Task.sleep(nanoseconds: 50_000_000)
            _ = engine.state
        }
        XCTAssertEqual(agents.calls("GET /agents/attachments/content").count, 5)
    }

    func testAPictureIsAskedForAgainAfterAFailure() async throws {
        var picture = Self.file(Self.second)
        picture["mime"] = "image/png"
        try await open([Self.sent("u1", files: [picture])], content: 502)
        await wait("asked") { agents.calls("GET /agents/attachments/content").count >= 1 }
        agents.edit { $0.other = { route, _, _ in
            route == "GET /agents/attachments/content" ? FakeCerea.Reply(body: Data("notes".utf8)) : nil
        } }
        engine.open(nil, in: .window)
        engine.open(ref, in: .window)
        await wait("the picture") {
            (engine.state.open?.messages.first?.blocks ?? []).contains {
                if case .images(let files) = $0 { files.first?.thumbnail != nil } else { false }
            }
        }
    }

    func testAPictureThatCannotBeReadIsNotAskedForAgain() async throws {
        var picture = Self.file(Self.second)
        picture["mime"] = "image/png"
        try await open([Self.sent("u1", files: [picture])], content: 404)
        await wait("asked") { agents.calls("GET /agents/attachments/content").count == 1 }
        try await attachNotes()
        XCTAssertTrue(engine.send("More", to: ref))
        await wait("sent") { sends.count == 1 }
        _ = engine.state
        XCTAssertEqual(agents.calls("GET /agents/attachments/content").count, 1)
    }

    func testAFileThatCannotBeReadLeavesTheTurn() async throws {
        try await open([Self.sent("u1", "Look", files: [Self.file(Self.first)])], content: 404)
        engine.tryAgain("u1", text: "Look", of: ref)
        await until { $0.notice?.problem == .filesUnreadable }
        XCTAssertEqual(reverts, 0)
        XCTAssertTrue(sends.isEmpty)
        XCTAssertTrue(agents.calls("POST /uploads").isEmpty)
    }

    func testAWithheldFileIsLeftOut() async throws {
        try await open([Self.sent("u1", files: [Self.file(nil, withheld: true), Self.file(Self.second)])])
        XCTAssertEqual(engine.state.open?.withheld, ["u1"])
        engine.tryAgain("u1", text: "", of: ref)
        await wait("sent") { sends.count == 1 }
        XCTAssertEqual(agents.calls("GET /agents/attachments/content").map { $0.query["fileId"] }, [Self.second])
        XCTAssertEqual(sends[0].body["uploads"] as? [String], ["up1"])
    }

    func testNothingButWithheldFilesLeavesTheTurn() async throws {
        try await open([Self.sent("u1", files: [Self.file(nil, withheld: true)])])
        engine.tryAgain("u1", text: "", of: ref)
        await until { $0.notice?.problem == .filesUnreadable }
        XCTAssertEqual(reverts, 0)
        XCTAssertTrue(sends.isEmpty)
    }

    func testAFailedUploadLeavesTheTurn() async throws {
        try await open([Self.sent("u1", "Look", files: [Self.file(Self.first)])])
        agents.edit { $0.uploads = false }
        engine.tryAgain("u1", text: "Look", of: ref)
        await until { $0.notice?.problem == .uploadFailed }
        XCTAssertEqual(reverts, 0)
        XCTAssertTrue(sends.isEmpty)
    }

    func testUploadsOfARefusedTakeBackAreCancelled() async throws {
        try await open([Self.sent("u1", "Look", files: [Self.file(Self.first)])], revert: 403)
        engine.tryAgain("u1", text: "Look", of: ref)
        await wait("cancelled") { !agents.calls("DELETE /uploads").isEmpty }
        XCTAssertTrue(sends.isEmpty)
        XCTAssertTrue(returned.isEmpty)
    }
}
#endif
