#if os(macOS) || os(Linux)
import Foundation
import XCTest
@testable import CereaCore

/// Saving a changed file, such as a PDF with marks, as a new version.
@MainActor
final class FileEditTests: APITestCase {
    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var refusal: (String, Int)?
        private var bodies: [[String: String]] = []
        private var sent: [String] = []
        private var newer: String?
        private var chatGone = false
        var refuse: (String, Int)? { get { read { refusal } } set { write { refusal = newValue } } }
        var saves: [[String: String]] { read { bodies } }
        var uploads: [String] { read { sent } }
        var superseded: String? { get { read { newer } } set { write { newer = newValue } } }
        var deleted: Bool { get { read { chatGone } } set { write { chatGone = newValue } } }
        private func read<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
        private func write(_ body: () -> Void) { lock.lock(); defer { lock.unlock() }; body() }

        func handle(_ request: FakeCerea.Request) -> FakeCerea.Reply? {
            let tus = ["Tus-Resumable: 1.0.0"]
            switch (request.method, request.route) {
            case ("POST", "/uploads"):
                return .init(status: 201, headers: tus + ["Location: /chat/api/v3/uploads/up1"])
            case ("PATCH", "/uploads/up1"):
                write { sent.append(request.body) }
                return .init(status: 204, headers: tus + ["Upload-Offset: \(request.body.utf8.count)"])
            case ("GET", "/uploads/up1"):
                return .json(#"{"id":"up1","name":"a.pdf","type":"application/pdf","size":1,"offset":1,"state":"ready"}"#)
            case ("GET", "/conversations/c"):
                return .json(#"{"code":"not_found","status":404}"#, status: 404, headers: [])
            case ("POST", "/conversations/c/files/f/versions"):
                let body = (try? JSONSerialization.jsonObject(with: Data(request.body.utf8)) as? [String: String]) ?? [:]
                write { bodies.append(body) }
                if let (code, status) = refuse {
                    return .json("{\"code\":\"\(code)\",\"status\":\(status),\"detail\":\"No.\"}", status: status, headers: [])
                }
                let n = saves.count + 1
                let other = superseded.map { "\"\($0)\"" } ?? "null"
                return .json("""
                {"fileId":"f","unchanged":false,"supersededVersionId":\(other),"version":{"id":"v\(n)","name":"a.pdf",
                "type":"application/pdf","size":3,"author":"user","messageId":"m","createdAt":"2026-12-25T10:00:00Z",
                "number":\(n),"current":true,"contentKey":"key\(n)","available":true}}
                """)
            default: return nil
            }
        }
    }

    private final class Marks: FileEditContent {
        var changes = "[]"
        var commits = 0
        var unwritable = false
        var written = 0
        func commit() { commits += 1 }
        func bytes() -> Data? {
            written += 1
            return unwritable ? nil : Data("%PDF \(changes) \(written)".utf8)
        }
    }

    private let server = Server()
    private let marks = Marks()
    private var context: PageContext!

    private func edit() -> FileEdit {
        let server = server
        routes { server.handle($0) }
        context = PageContext(client: client, engine: nil)
        let target = FileEdit.Target(conversation: "c", fileID: "f", versionID: "v1", contentKey: "key1", name: "reports/a.pdf")
        return FileEdit(context, target: target, leaf: "m9", content: marks)
    }

    func testSavingMakesAVersionFromTheOneRead() async {
        let edit = edit()
        var rereads = 0
        edit.changed = { rereads += 1 }
        XCTAssertFalse(edit.unsaved)
        let nothing = await edit.save()
        XCTAssertTrue(nothing)
        XCTAssertEqual(edit.saved, .unchanged)
        XCTAssertEqual(server.saves.count, 0)

        marks.changes = "a"
        edit.look()
        XCTAssertTrue(edit.dirty)
        let saved = await edit.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(server.uploads, ["%PDF a 1"])
        XCTAssertEqual(server.saves[0]["uploadId"], "up1")
        XCTAssertEqual(server.saves[0]["baseVersionId"], "v1")
        XCTAssertEqual(server.saves[0]["baseContentKey"], "key1")
        XCTAssertEqual(server.saves[0]["leafId"], "m9")
        XCTAssertEqual([edit.target.versionID, edit.target.contentKey], ["v2", "key2"])
        XCTAssertEqual(edit.saved, .saved(superseded: false))
        XCTAssertEqual(rereads, 1)
        XCTAssertFalse(edit.unsaved)
        XCTAssertFalse(edit.dirty)

        // The next save starts from what the last one made.
        marks.changes = "ab"
        server.superseded = "v9"
        _ = await edit.save()
        XCTAssertEqual(server.saves[1]["baseVersionId"], "v2")
        XCTAssertEqual(edit.saved, .saved(superseded: true))
    }

    func testARefusedSaveKeepsTheChangesAndIsSentAgainUnderTheSameName() async {
        let edit = edit()
        marks.changes = "a"
        server.refuse = ("file_locked", 409)
        let saved = await edit.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(edit.state, .failed(.locked))
        XCTAssertTrue(edit.unsaved)
        XCTAssertEqual(edit.copy(), Data("%PDF a 1".utf8))

        server.refuse = nil
        let again = await edit.save()
        XCTAssertTrue(again)
        XCTAssertEqual(marks.written, 1)
        XCTAssertEqual(server.saves[0]["requestId"], server.saves[1]["requestId"])
        XCTAssertEqual(edit.state, .editing)

        // Other changes are another save.
        marks.changes = "b"
        _ = await edit.save()
        XCTAssertNotEqual(server.saves[2]["requestId"], server.saves[1]["requestId"])
    }

    func testRefusalsAreSaidApart() async {
        let edit = edit()
        marks.changes = "a"
        let cases: [(String, Int, FileEdit.Problem)] = [
            ("file_too_large", 413, .tooLarge), ("rate_limited", 429, .busy), ("limit_reached", 409, .full),
            ("gone", 410, .baseMissing), ("conflict", 409, .conflict("No.")),
        ]
        for (code, status, problem) in cases {
            server.refuse = (code, status)
            let saved = await edit.save()
            XCTAssertFalse(saved)
            XCTAssertEqual(edit.state, .failed(problem), code)
        }
        marks.unwritable = true
        marks.changes = "b"
        _ = await edit.save()
        XCTAssertEqual(edit.state, .failed(.unwritable))
        edit.discard()
        XCTAssertFalse(edit.unsaved)
    }

    func testAChangeLeftBehindIsKeptUntilItIsSaved() async {
        let edit = edit()
        let kept = UnsavedEdits()
        marks.changes = "a"
        server.refuse = ("file_locked", 409)
        let left = await kept.leave(edit).value
        XCTAssertFalse(left)
        XCTAssertTrue(kept.hasUnsaved)
        let still = await kept.saveAll()
        XCTAssertFalse(still)
        let taken = kept.takeFile(conversation: "c", name: "reports/a.pdf", context: context)
        XCTAssertTrue(taken === edit)
        XCTAssertFalse(kept.hasUnsaved)

        _ = await kept.leave(edit).value
        server.refuse = nil
        let saved = await kept.saveAll()
        XCTAssertTrue(saved)
        XCTAssertNil(kept.takeFile(conversation: "c", name: "reports/a.pdf", context: context))

        marks.changes = "c"
        server.refuse = ("file_locked", 409)
        _ = await kept.leave(edit).value
        kept.discardAll()
        XCTAssertFalse(kept.hasUnsaved)
        XCTAssertFalse(edit.unsaved)
    }

    func testAChangeOfADeletedChatIsNotKept() async {
        let edit = edit()
        let kept = UnsavedEdits()
        marks.changes = "a"
        server.refuse = ("not_found", 404)
        let left = await kept.leave(edit).value
        XCTAssertTrue(left)
        XCTAssertFalse(kept.hasUnsaved)
    }

    func testOnlyTheNewestKeptVersionIsEdited() throws {
        let file = try JSONDecoder().decode(ConversationFile.self, from: Data("""
        {"id":"f","name":"a.pdf","currentVersionId":"v2","versions":[
        {"id":"v1","name":"a.pdf","type":"application/pdf","size":1,"contentKey":"k1","available":true},
        {"id":"v2","name":"a.pdf","type":"application/pdf","size":1,"contentKey":"k2","available":true},
        {"id":"v3","name":"a.pdf","type":"application/pdf","contentKey":"k3","available":false}]}
        """.utf8))
        XCTAssertEqual(try FileEdit.editable(file, version: "v2").get().contentKey, "k2")
        XCTAssertEqual(FileEdit.editable(file, version: "v1"), .failure(.newer))
        XCTAssertEqual(FileEdit.editable(file, version: "v3"), .failure(.gone))
        XCTAssertEqual(FileEdit.editable(file, version: "none"), .failure(.gone))
    }

    func testAFilledSignatureIsFoundAndAnEmptyOneIsNot() {
        let body = String(repeating: "x", count: 100)
        func signed(_ text: String) -> Bool { PDFSignature.isSigned(Data((text + body).utf8)) }
        XCTAssertTrue(signed("<< /ByteRange [0 10 20 30] >>"))
        XCTAssertTrue(signed("/ByteRange[ 0 10 20 30 ]"))
        XCTAssertFalse(signed("/ByteRange [0 ********** ********** **********]"))
        XCTAssertFalse(signed("/ByteRange [0 10 20 3000]"))
        XCTAssertFalse(signed("/ByteRange [0 30 20 10]"))
        XCTAssertFalse(signed("/ByteRange [1 10 20 30]"))
        XCTAssertFalse(signed("no signature here /Byte"))
        XCTAssertTrue(signed("/ByteRange [] /ByteRange [0 1 2 3]"))
    }

    func testUndoAndRedo() {
        var history = EditHistory<Int>()
        XCTAssertNil(history.undo())
        history.record(1)
        history.record(2)
        XCTAssertEqual(history.undo(), 2)
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.redo(), 2)
        XCTAssertEqual(history.undo(), 2)
        history.record(3)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.undo(), 3)
        XCTAssertEqual(history.undo(), 1)
        XCTAssertFalse(history.canUndo)
    }
}
#endif
