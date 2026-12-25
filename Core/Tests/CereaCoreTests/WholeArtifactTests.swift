#if os(macOS) || os(Linux)
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CereaCore

/// A version that builds on a deleted one, on a server that sends no whole text with it.
@MainActor
final class WholeArtifactTests: EngineTestCase {
    private func part(_ operation: String, _ extra: [String: Any]) -> [String: Any] {
        ["id": "p-" + operation, "type": "artifact", "identifier": "doc", "operation": operation, "complete": true,
         "artifactType": "text/markdown", "text": ""].merging(extra) { $1 }
    }

    private func reply(_ id: String, after parent: String, _ part: [String: Any]) {
        chats.put(.init(id: id + "-u", parent: parent, role: "user", text: "go on", status: nil), in: "a")
        chats.put(.init(id: id, parent: id + "-u", role: "assistant", text: "", status: "done", parts: [part]), in: "a")
    }

    func testTheNewestVersionsTextIsReadAndLaterUpdatesBuildOnIt() async throws {
        reply("v1", after: "a-a0", part("create", ["deleted": true]))
        reply("v2", after: "v1", part("update", ["edits": [["old": "x", "new": "y"]]]))
        let reads = Counter()
        fake.set { [chats] server in
            server.routes = { r in
                guard r.route == "/conversations/a/artifacts/content" else { return chats.handle(r) }
                // Fails once, for "Try Again".
                if reads.next() == 1 { return .json(#"{"code":"internal","status":500}"#, status: 500) }
                return FakeCerea.Reply(headers: ["Content-Type: text/plain"], body: Data("one two".utf8))
            }
        }
        await signIn()
        engine.open("a")
        await until { $0.transcript.items.wholeKey("doc") != nil }
        let failed = await engine.wholeArtifact("doc")
        XCTAssertNil(failed)
        let text = await engine.wholeArtifact("doc")
        XCTAssertEqual(text, "one two")
        let latest = try XCTUnwrap(engine.state.transcript.items.artifact("doc")?.latest)
        XCTAssertEqual(latest.content, "one two")
        XCTAssertFalse(latest.partial)
        XCTAssertNotNil(engine.state.transcript.items.editable("doc"))
        // Not asked again.
        let again = await engine.wholeArtifact("doc")
        XCTAssertEqual(again, "one two")
        XCTAssertEqual(reads.value, 2)

        reply("v3", after: "v2", part("update", ["edits": [["old": "two", "new": "three"]]]))
        engine.reread()
        await until { $0.transcript.items.artifact("doc")?.versions.count == 3 }
        XCTAssertEqual(engine.state.transcript.items.artifact("doc")?.latest.content, "one three")
        XCTAssertEqual(engine.state.transcript.items.artifact("doc")?.latest.partial, false)
    }

    func testItIsNotAskedForWhereAnotherBranchHoldsTheArtifact() async {
        reply("v1", after: "a-a0", part("create", ["deleted": true]))
        reply("v2", after: "v1", part("update", ["edits": []]))
        // Another answer to the same question, which writes it too.
        chats.put(.init(id: "other", parent: "v1-u", role: "assistant", text: "", status: "done",
                        parts: [part("create", ["text": "elsewhere"])]), in: "a")
        chats.put(.init(id: "v4-u", parent: "v2", role: "user", text: "and", status: nil), in: "a")
        chats.put(.init(id: "v4", parent: "v4-u", role: "assistant", text: "Done", status: "done"), in: "a")
        await signIn()
        engine.open("a")
        await until { !$0.transcript.items.elsewhere.isEmpty }
        XCTAssertEqual(engine.state.transcript.items.artifact("doc")?.latest.partial, true)
        XCTAssertNil(engine.state.transcript.items.wholeKey("doc"))
        let text = await engine.wholeArtifact("doc")
        XCTAssertNil(text)
        XCTAssertFalse(chats.logged.contains { $0.hasSuffix("/artifacts/content") })
    }
}
#endif
