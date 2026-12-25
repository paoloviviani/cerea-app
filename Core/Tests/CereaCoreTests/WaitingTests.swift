#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

/// The queue of a chat on the server: messages sent while a reply runs.
final class FakeWaiting: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var rows: [[String: Any]] = []
    /// Ids taken back or sent, which a repeat cannot make again.
    private var done: [String: String] = [:]
    private var posted: [String] = []
    private var withdrawn: [String] = []
    private var reads = 0
    /// Adds and withdrawals to take and then cut off before the answer.
    var loseAdd = 0
    var loseDelete = 0
    /// Adds that never arrive.
    var failAdd = 0
    var refuseAdd: (status: Int, code: String)?
    /// Said by the event stream once it is signalled.
    let changed = DispatchSemaphore(value: 0)

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    var posts: [String] { locked { posted } }
    var deletes: [String] { locked { withdrawn } }
    var listed: Int { locked { reads } }
    var texts: [String] { locked { rows.map { $0["text"] as? String ?? "" } } }
    var ids: [String] { locked { rows.map { $0["id"] as! String } } }

    func set(_ change: (FakeWaiting) -> Void) { locked { change(self) } }

    func add(_ id: String, waitsFor: String, text: String, state: String = "waiting",
             uploads: [[String: Any]] = []) {
        locked {
            rows.append(["id": id, "waitsFor": waitsFor, "text": text, "state": state, "uploads": uploads, "files": [],
                         "createdAt": "2026-12-22T10:00:00.000Z"])
        }
    }

    /// Stop or a failed reply: held.
    func hold() { locked { for i in rows.indices { rows[i]["state"] = "held" } } }

    func remove() { locked { for row in rows { done[row["id"] as! String] = "sent" }; rows = [] } }

    private func json(_ value: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }

    private func problem(_ status: Int, _ code: String) -> FakeCerea.Reply {
        .json(json(["code": code, "status": status, "detail": code, "title": code]), status: status)
    }

    private var cut: FakeCerea.Reply {
        var reply = FakeCerea.Reply(status: 200, headers: ["Content-Length: 500"])
        reply.stream = { _ in }
        return reply
    }

    private var uploaded = 0
    private(set) var cancelled: [String] = []

    private func upload(_ r: FakeCerea.Request, _ path: [String]) -> FakeCerea.Reply {
        let tus = ["Tus-Resumable: 1.0.0"]
        switch r.method {
        case "POST":
            let id = locked { uploaded += 1; return "up\(uploaded)" }
            return .init(status: 201, headers: tus + ["Location: /chat/api/v3/uploads/\(id)"])
        case "PATCH": return .init(status: 204, headers: tus + ["Upload-Offset: \(r.data.count)"])
        case "DELETE":
            locked { cancelled.append(path[1]) }
            return .init(status: 204, headers: tus)
        default:
            return .json(json(["id": path[1], "name": "note.txt", "type": "text/plain", "size": 4, "offset": 4, "state": "ready"]))
        }
    }

    func handle(_ r: FakeCerea.Request) -> FakeCerea.Reply? {
        let path = r.route.split(separator: "/").map(String.init)
        if r.method == "GET", path == ["events"] {
            var reply = FakeCerea.Reply(headers: ["Content-Type: text/event-stream"])
            reply.stream = { [changed] out in
                out.write("event: snapshot\ndata: {\"replies\":[],\"approvals\":[],\"tasks\":[]}\n\n")
                if changed.wait(timeout: .now() + 30) == .success {
                    out.write("event: waiting_messages\ndata: {\"conversationId\":\"a\",\"messages\":[]}\n\n")
                }
                out.waitForHangUp()
            }
            return reply
        }
        if r.method == "GET", path.first == "uploads", path.last == "content" {
            return FakeCerea.Reply(headers: ["Content-Type: text/plain"], body: Data("away".utf8))
        }
        if path.first == "uploads" { return upload(r, path) }
        guard path.count >= 3, path[0] == "conversations", path[2] == "waiting-messages" else { return nil }
        lock.lock(); defer { lock.unlock() }
        switch r.method {
        case "GET":
            reads += 1
            return .json(json(["items": rows]))
        case "POST":
            posted.append(r.body)
            if failAdd > 0 { failAdd -= 1; return problem(502, "internal") }
            if let refuseAdd { self.refuseAdd = nil; return problem(refuseAdd.status, refuseAdd.code) }
            let body = (try? JSONSerialization.jsonObject(with: Data(r.body.utf8))) as? [String: Any] ?? [:]
            let id = body["messageId"] as! String
            if done[id] == "withdrawn" { return problem(410, "gone") }
            var row = rows.first { $0["id"] as? String == id }
            if row == nil {
                let uploads = (body["uploads"] as? [String] ?? []).map { ["id": $0, "name": "note.txt", "type": "text/plain", "size": 4] as [String: Any] }
                row = ["id": id, "waitsFor": body["waitsFor"]!, "text": body["text"] ?? "", "state": done[id] ?? "waiting",
                       "uploads": uploads, "files": [], "createdAt": "2026-12-22T10:00:00.000Z"]
                if done[id] == nil { rows.append(row!) }
            }
            if loseAdd > 0 { loseAdd -= 1; return cut }
            return .json(json(row!), status: 201)
        case "DELETE":
            let id = path[3]
            withdrawn.append(id)
            if done[id] == "sent" { return problem(409, "conflict") }
            guard let i = rows.firstIndex(where: { $0["id"] as? String == id }) else { return problem(404, "not_found") }
            let row = rows.remove(at: i)
            done[id] = "withdrawn"
            if loseDelete > 0 { loseDelete -= 1; return cut }
            return .json(json(row))
        default: return nil
        }
    }
}

@MainActor
final class WaitingTests: EngineTestCase {
    private var queue = FakeWaiting()
    private var taken: [UnsentText] = []

    override func setUp() async throws {
        try await super.setUp()
        queue = FakeWaiting()
        taken = []
        // A pause between tries is waited out by the test, not passed at once.
        pacing = TestPacing(holds: { $0 > 40 || ($0 > 0.3 && $0 != 2) })
        serve(revision: 4)
        configure = { [unowned self] env in env.takenBack = { [unowned self] in self.taken.append($0) } }
        engine.suspend()
        make()
    }

    private func serve(revision: Int) {
        fake.set { [chats, queue] in
            $0.revision = revision
            $0.routes = { queue.handle($0) ?? chats.handle($0) }
        }
    }

    override func tearDown() async throws {
        queue.changed.signal()
        try await super.tearDown()
    }

    /// Chat "a" with a reply being written.
    private func replying() async -> String {
        await signIn()
        engine.open("a")
        await until { $0.transcript.messages.count == 2 }
        chats.holdReplies = true
        XCTAssertTrue(engine.send("go"))
        await until { Self.texts($0).last == "Hello " }
        return engine.state.transcript.messages.last!.id
    }

    private func wait(_ check: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<1000 {
            if check() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("did not happen", file: file, line: line)
    }

    private func body(_ i: Int) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(queue.posts[i].utf8)) as? [String: Any])
    }

    func testAnOlderServerTakesNothingWhileItReplies() async throws {
        serve(revision: 3)
        _ = await replying()
        XCTAssertFalse(engine.state.composer.canQueue)
        XCTAssertFalse(engine.send("wait for me"))
        XCTAssertFalse(engine.stopAndSend("now"))
        XCTAssertEqual(queue.posts, [])
        XCTAssertEqual(queue.listed, 0)
        XCTAssertEqual(chats.posts.count, 1)
    }

    func testAMessageSentDuringAReplyWaitsOnTheServer() async throws {
        let reply = await replying()
        XCTAssertTrue(engine.state.composer.canQueue)
        XCTAssertTrue(engine.send("and pears?"))
        XCTAssertEqual(engine.state.composer.waiting.map(\.text), ["and pears?"])
        await until { $0.composer.waiting.first?.busy == false }
        XCTAssertEqual(try body(0)["waitsFor"] as? String, reply)
        XCTAssertEqual(try body(0).keys.sorted(), ["messageId", "text", "timezone", "waitsFor"])
        XCTAssertEqual(chats.posts.count, 1, "never also sent as a message")
        XCTAssertTrue(engine.send("and plums?"))
        await until { $0.composer.waiting.count == 2 && $0.composer.waiting.allSatisfy { !$0.busy } }
        XCTAssertEqual(queue.texts, ["and pears?", "and plums?"])
    }

    /// The server sends it: the line gives way to the message in the thread.
    func testOnceSentTheLineIsTheMessageInTheThread() async throws {
        let reply = await replying()
        engine.send("and pears?")
        await until { $0.composer.waiting.first?.busy == false }
        chats.put(.init(id: "w-u", parent: reply, role: "user", text: "and pears?", status: nil), in: "a")
        chats.put(.init(id: "w-a", parent: "w-u", role: "assistant", text: "Pears too.", status: "done"), in: "a")
        queue.remove()
        chats.release(reply)
        await until { $0.composer.waiting.isEmpty && Self.texts($0).last == "Pears too." }
        XCTAssertEqual(Self.texts(engine.state).filter { $0 == "and pears?" }.count, 1)
        XCTAssertEqual(taken, [])
    }

    func testALostAnswerIsAskedAgainAndTheMessageIsThereOnce() async throws {
        _ = await replying()
        queue.set { $0.loseAdd = 1 }
        engine.send("once")
        await until { $0.composer.waiting.first?.unconfirmed == true }
        await pacing.waitForSleeper { $0 <= 40 }
        pacing.advance(30)
        await until { $0.composer.waiting.first?.unconfirmed == false && $0.composer.waiting.first?.busy == false }
        XCTAssertEqual(queue.posts.count, 2)
        XCTAssertEqual(queue.posts[0], queue.posts[1])
        XCTAssertEqual(queue.texts, ["once"])
        XCTAssertEqual(taken, [])
    }

    func testEditingOneThatNeverArrivedGivesItsWordsBackOnce() async throws {
        _ = await replying()
        queue.set { $0.failAdd = 1 }
        engine.send("never arrived")
        await until { $0.composer.waiting.first?.unconfirmed == true && $0.composer.waiting.first?.busy == false }
        XCTAssertEqual(engine.unsentTexts().map(\.text), ["never arrived"], "kept if the app quits now")
        engine.editWaiting(engine.state.composer.waiting[0].id)
        await until { $0.composer.waiting.isEmpty }
        XCTAssertEqual(taken, [UnsentText(chatID: "a", text: "never arrived")])
        XCTAssertEqual(queue.posts.count, 1)
        XCTAssertEqual(engine.unsentTexts(), [])
    }

    func testARefusedOneComesBackToTheBoxWithItsFile() async throws {
        _ = await replying()
        queue.set { $0.refuseAdd = (409, "limit_reached") }
        let file = URL(fileURLWithPath: dir + "/note.txt")
        try Data("note".utf8).write(to: file)
        engine.attach([(file, "text/plain")])
        await until { $0.composer.attachments.first?.sent == nil && !$0.composer.attachments.isEmpty }
        XCTAssertTrue(engine.send("too many"))
        XCTAssertEqual(engine.state.composer.attachments, [])
        await until { $0.composer.waiting.isEmpty }
        XCTAssertEqual(taken.map(\.text), ["too many"])
        XCTAssertEqual(engine.state.composer.attachments.map(\.name), ["note.txt"])
        XCTAssertEqual(engine.state.notice?.what, .waiting)
        XCTAssertEqual(engine.state.notice?.problem, .limitReached)
    }

    func testEditAndCancel() async throws {
        _ = await replying()
        let file = URL(fileURLWithPath: dir + "/note.txt")
        try Data("note".utf8).write(to: file)
        engine.attach([(file, "text/plain")])
        await until { $0.composer.attachments.first?.sent == nil && !$0.composer.attachments.isEmpty }
        engine.send("first")
        engine.send("second")
        await until { $0.composer.waiting.count == 2 && $0.composer.waiting.allSatisfy { !$0.busy } }
        XCTAssertEqual(engine.state.composer.waiting[0].files, 1)
        engine.editWaiting(engine.state.composer.waiting[0].id)
        await until { $0.composer.waiting.map(\.text) == ["second"] && $0.composer.attachments.first?.sent == nil && !$0.composer.attachments.isEmpty }
        XCTAssertEqual(taken.map(\.text), ["first"])
        XCTAssertEqual(engine.state.composer.attachments.map(\.name), ["note.txt"])
        // Uploaded anew: the old one is let go.
        await wait { queue.cancelled.contains("up1") }
        engine.cancelWaiting(engine.state.composer.waiting[0].id)
        await until { $0.composer.waiting.isEmpty }
        XCTAssertEqual(taken.map(\.text), ["first"], "cancelled words are dropped")
        XCTAssertEqual(queue.texts, [])
    }

    func testAFileOfAMessageFromAnotherDeviceIsFetched() async throws {
        let reply = await replying()
        queue.add("other", waitsFor: reply, text: "from the phone",
                  uploads: [["id": "up9", "name": "photo.txt", "type": "text/plain", "size": 4]])
        engine.setActive(true)
        await until { $0.composer.waiting.map(\.text) == ["from the phone"] }
        engine.editWaiting("other")
        await until { $0.composer.attachments.map(\.name) == ["photo.txt"] && $0.composer.attachments[0].sent == nil }
        XCTAssertEqual(taken.map(\.text), ["from the phone"])
    }

    /// The server took it back and the answer was lost: asked again it has nothing, and the words
    /// still come back, once.
    func testALostAnswerToTakingBackKeepsTheWords() async throws {
        _ = await replying()
        engine.send("keep me")
        await until { $0.composer.waiting.first?.busy == false }
        queue.set { $0.loseDelete = 1 }
        engine.editWaiting(queue.ids[0])
        await pacing.waitForSleeper { $0 <= 40 }
        XCTAssertEqual(engine.unsentTexts().map(\.text), ["keep me"])
        pacing.advance(30)
        await until { $0.composer.waiting.isEmpty }
        await wait { !taken.isEmpty }
        XCTAssertEqual(taken.map(\.text), ["keep me"])
        XCTAssertEqual(queue.deletes.count, 2)
    }

    func testStopBringsWhatWaitedBackToTheBox() async throws {
        _ = await replying()
        engine.send("one")
        engine.send("two")
        await until { $0.composer.waiting.count == 2 && $0.composer.waiting.allSatisfy { !$0.busy } }
        queue.hold()
        engine.stop()
        await until { !$0.composer.streaming && $0.composer.waiting.isEmpty }
        await wait { taken.count == 2 }
        XCTAssertEqual(taken.map(\.text), ["one", "two"])
        XCTAssertEqual(queue.texts, [])
    }

    func testStopTakesBackOneTheServerNeverGot() async throws {
        _ = await replying()
        queue.set { $0.failAdd = 1 }
        engine.send("lost on the way")
        await until { $0.composer.waiting.first?.unconfirmed == true && $0.composer.waiting.first?.busy == false }
        engine.stop()
        await wait { !taken.isEmpty }
        XCTAssertEqual(taken.map(\.text), ["lost on the way"])
        XCTAssertEqual(queue.posts.count, 1, "not sent after Stop")
        XCTAssertEqual(engine.state.composer.waiting, [])
    }

    /// Held on the server, with nobody who pressed Stop: a device with the chat open takes it.
    func testHeldMessagesAreTakenByADeviceThatHasTheChatOpen() async throws {
        await signIn()
        queue.add("h", waitsFor: "a-a0", text: "left behind", state: "held")
        engine.open("a")
        await wait { !taken.isEmpty }
        XCTAssertEqual(taken.map(\.text), ["left behind"])
        XCTAssertEqual(queue.deletes, ["h"])
    }

    func testHeldMessagesStayWhileTheUserIsElsewhere() async throws {
        await signIn()
        engine.open("a")
        await until { $0.transcript.messages.count == 2 }
        engine.setActive(false)
        queue.add("h", waitsFor: "a-a0", text: "for later", state: "held")
        queue.changed.signal()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(queue.deletes, [])
        engine.setActive(true)
        await wait { !taken.isEmpty }
        XCTAssertEqual(taken.map(\.text), ["for later"])
    }

    func testTheFeedSaysAnotherDeviceAddedOne() async throws {
        let reply = await replying()
        queue.add("other", waitsFor: reply, text: "added elsewhere")
        queue.changed.signal()
        await until { $0.composer.waiting.map(\.text) == ["added elsewhere"] }
        // And took it back again.
        queue.remove()
        engine.setActive(true)
        await until { $0.composer.waiting.isEmpty }
        XCTAssertEqual(taken, [])
    }

    func testStopAndSend() async throws {
        let reply = await replying()
        XCTAssertTrue(engine.stopAndSend("instead"))
        XCTAssertEqual(engine.state.composer.waiting.map(\.text), ["instead"])
        chats.holdReplies = false
        await until { !$0.composer.streaming && $0.composer.waiting.isEmpty && Self.texts($0).contains("instead") }
        XCTAssertTrue(chats.stops.contains { $0.hasPrefix(reply) })
        XCTAssertEqual(chats.posts.count, 2)
        XCTAssertEqual(queue.posts, [])
        XCTAssertEqual(taken, [])
    }

    /// The server takes the stop before the reply has ended, and would refuse a send under it.
    func testStopAndSendWaitsForTheReplyToEnd() async throws {
        _ = await replying()
        chats.stopsAfterReads = 3
        chats.holdReplies = false
        XCTAssertTrue(engine.stopAndSend("instead"))
        await wait { chats.posts.count == 2 }
        XCTAssertTrue(pacing.slept.contains(0.25), "asked again until the reply was over")
        await until { $0.composer.waiting.isEmpty && Self.texts($0).contains("instead") }
        XCTAssertNil(engine.state.transcript.messages.last { $0.role == .user }?.blocks.first {
            if case .notSent = $0 { true } else { false }
        })
        XCTAssertEqual(taken, [])
    }

    /// The server gives back what waited only once, so the request for it must not be one that the
    /// system makes again by itself: it has a connection of its own.
    func testTakingBackUsesAConnectionOfItsOwn() async throws {
        fake.set { $0.keepAlive = true }
        _ = await replying()
        engine.send("keep")
        await until { $0.composer.waiting.first?.busy == false }
        engine.editWaiting(queue.ids[0])
        await until { $0.composer.waiting.isEmpty }
        let log = fake.requests
        let delete = try XCTUnwrap(log.firstIndex { $0.method == "DELETE" })
        XCTAssertFalse(log[..<delete].contains { $0.connection == log[delete].connection })
    }

    /// The reply's own send has no answer yet: the message is queued once it has.
    func testAMessageBehindASendThatIsNotTakenYet() async throws {
        await signIn()
        engine.open("a")
        await until { $0.transcript.messages.count == 2 }
        chats.holdReplies = true
        let arrived = expectation(description: "post")
        let gate = chats.hold("post") { arrived.fulfill() }
        engine.send("go")
        await fulfillment(of: [arrived], timeout: 10)
        engine.send("then this")
        XCTAssertEqual(queue.posts, [])
        XCTAssertEqual(engine.state.composer.waiting.map(\.text), ["then this"])
        gate.signal()
        await wait { !queue.posts.isEmpty }
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(chats.posts[0].utf8)) as? [String: Any])
        XCTAssertEqual(try body(0)["waitsFor"] as? String, sent["replyId"] as? String)
    }

    func testAChatDeletedElsewhereLeavesTheWords() async throws {
        _ = await replying()
        queue.set { $0.failAdd = 1 }
        engine.send("do not lose me")
        await until { $0.composer.waiting.first?.unconfirmed == true }
        engine.account?.abandonWaiting(engine.account!.openChat!)
        XCTAssertEqual(taken, [UnsentText(chatID: nil, text: "do not lose me")])
    }
}
#endif
