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
                      revert: Int = 204) async throws {
        agents.edit { fake in
            fake.uploads = true
            fake.other = { route, _, _ in
                switch route {
                case "GET /agents/attachments/content":
                    if content == 200 { return FakeCerea.Reply(body: Data("notes".utf8)) }
                    return FakeCerea.Reply.json(#"{"code":"not_found"}"#, status: content)
                case "POST /agents/revert":
                    if revert == 204 { return FakeCerea.Reply.json("", status: revert) }
                    return FakeCerea.Reply.json(#"{"code":"forbidden"}"#, status: revert)
                default: return nil
                }
            }
        }
        try serverRevision(revision)
        serve(); make()
        await openSession(messages)
        if revision >= 10 { await until("the revision") { $0.open?.filesAlone == true } }
    }

    private var reverts: Int { agents.calls("POST /agents/revert").count }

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
        XCTAssertEqual(sends[0].body["uploads"] as? [String], ["up1"])
        XCTAssertEqual(engine.state.open?.attachments.count, 1)
        XCTAssertTrue(returned.isEmpty)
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
