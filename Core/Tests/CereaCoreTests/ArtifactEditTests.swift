#if os(macOS) || os(Linux)
import Foundation
import XCTest
@testable import CereaCore

/// Editing and saving an artifact, taking turns with the assistant.
@MainActor
final class ArtifactEditTests: APITestCase {
    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var held = false
        private var refuse = false
        private var saves: [String] = []
        private var signals: [String] = []
        var locked: Bool { get { read { held } } set { write { held = newValue } } }
        var conflicts: Bool { get { read { refuse } } set { write { refuse = newValue } } }
        var saved: [String] { read { saves } }
        var said: [String] { read { signals } }
        private func read<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
        private func write(_ body: () -> Void) { lock.lock(); defer { lock.unlock() }; body() }

        func handle(_ request: FakeCerea.Request) -> FakeCerea.Reply? {
            let body = (try? JSONSerialization.jsonObject(with: Data(request.body.utf8)) as? [String: Any]) ?? [:]
            if request.path.hasSuffix("/documents/editor") {
                write { signals.append(body["action"] as? String ?? "") }
                return .json("{\"locked\":\(locked)}")
            }
            if request.path.hasSuffix("/documents/versions") {
                if conflicts { return .json(#"{"code":"conflict","status":409}"#, status: 409, headers: []) }
                write { saves.append("\(body["baseVersion"] ?? "") \(body["content"] ?? "")") }
                return .json("{\"version\":\((body["baseVersion"] as? Int ?? 0) + 1),\"unchanged\":false}")
            }
            if request.path.contains("/slides/pptx") { return .init(headers: ["X-Export-Dropped: 2"], body: Data("PK".utf8)) }
            return nil
        }
    }

    private let server = Server()

    private func editor() -> DocumentEditor {
        let server = server
        routes { server.handle($0) }
        let version = ArtifactVersion(type: .markdown, title: "Doc", content: "one", change: .create, number: 1, messageID: "m1")
        return DocumentEditor(PageContext(client: client, engine: nil), conversation: "c", identifier: "doc", version: version)
    }

    func testSavingMakesTheNextVersion() async {
        let editor = editor()
        var changes = 0
        editor.changed = { changes += 1 }
        let unchanged = await editor.save()
        XCTAssertTrue(unchanged)
        XCTAssertEqual(server.saved, [])
        editor.text = "two"
        XCTAssertTrue(editor.dirty)
        let saved = await editor.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(server.saved, ["1 two"])
        XCTAssertEqual([editor.base, changes], [2, 1])
        XCTAssertFalse(editor.dirty)
        let closed = await editor.close(saving: true)
        XCTAssertTrue(closed)
        XCTAssertEqual(server.said, ["close"])
    }

    func testTheAssistantsTurnSavesAndLocks() async {
        let editor = editor()
        editor.text = "typed"
        server.locked = true
        await editor.beat()
        XCTAssertEqual(editor.state, .locked)
        XCTAssertEqual(server.saved, ["1 typed"])
        XCTAssertEqual(server.said, ["beat", "ack"])
        server.locked = false
        await editor.beat()
        XCTAssertEqual(editor.state, .editing)
        // What the assistant wrote is shown when nothing is unsaved.
        editor.follow(ArtifactVersion(type: .markdown, title: "Doc", content: "theirs", change: .update, number: 3, messageID: "m3"))
        XCTAssertEqual([editor.text, "\(editor.base)", editor.message], ["theirs", "3", "m3"])
    }

    func testAChangeMadeMeanwhileKeepsWhatWasTyped() async {
        let editor = editor()
        editor.text = "mine"
        server.conflicts = true
        let saved = await editor.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(editor.state, .conflict)
        XCTAssertEqual(editor.text, "mine")
        let closed = await editor.close(saving: true)
        XCTAssertFalse(closed, "not while it is unsaved")
        let newest = ArtifactVersion(type: .markdown, title: "Doc", content: "theirs", change: .update, number: 4, messageID: "m4")
        server.conflicts = false
        editor.keepMine(on: newest)
        let again = await editor.save()
        XCTAssertTrue(again)
        XCTAssertEqual(server.saved, ["4 mine"])
    }

    func testAPowerPointSaysWhatWasLeftOut() async throws {
        _ = editor()
        let answer = try await client.slidesPowerPoint(content: "# a")
        XCTAssertEqual(answer.dropped, 2)
        XCTAssertEqual(answer.0, Data("PK".utf8))
    }

    func testAVersionOpensItselfOnce() {
        var items = ChatItems()
        var part = MessagePart(id: "p", type: .artifact, text: "a", complete: false)
        part.identifier = "doc"; part.artifactType = "markdown"
        let writing = Message(id: "m", role: .assistant, parts: [part], status: .running)
        items.apply(writing)
        var auto = AutoOpen()
        XCTAssertEqual(auto.next(items, allowed: true), "doc")
        XCTAssertNil(auto.next(items, allowed: true), "closed stays closed")
        var narrow = AutoOpen()
        XCTAssertNil(narrow.next(items, allowed: false))
        XCTAssertNil(narrow.next(items, allowed: true), "once for a version")
        XCTAssertNil(items.editable("doc"), "not while it is written")
    }
}
#endif
