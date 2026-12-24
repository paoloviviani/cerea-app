#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

@MainActor
final class CodeFilesTests: CodeModelCase {
    private func model() -> CodeFilesModel { CodeFilesModel(context, computer: "c1", folder: "w1") }
    private func text(_ content: String, revision: String, size: Int? = nil) -> FakeCerea.Reply {
        Scripted.json(["path": "a.txt", "revision": revision, "size": size ?? content.utf8.count, "offset": 0,
                       "length": content.utf8.count, "eof": true, "kind": "text", "mime": "text/plain",
                       "encoding": "utf-8", "content": content])
    }
    private func saved(_ revision: String) -> FakeCerea.Reply {
        Scripted.json(["entry": ["name": "a.txt", "path": "a.txt", "type": "file", "size": 3, "revision": revision]])
    }

    func testTheTreeListsFoldersFirstAndHidesDotFiles() async {
        server.on("GET /workspaces/files", json: ["entries": [
            ["name": "z.txt", "path": "z.txt", "type": "file"], ["name": ".env", "path": ".env", "type": "file"],
            ["name": "src", "path": "src", "type": "directory"]]])
        server.on("GET /workspaces/files/status", json: ["isGitRepo": true, "entries": [["path": "src/x.c", "x": ".", "y": "M"]]])
        let files = model()
        await files.refresh()
        XCTAssertEqual(files.rows.map(\.entry.name), ["src", "z.txt"])
        files.showHidden = true
        XCTAssertEqual(files.rows.map(\.entry.name), ["src", ".env", "z.txt"])
        XCTAssertEqual(files.badges, ["src/x.c": "M", "src": "M"])
    }

    func testSavingSendsTheRevisionThatWasRead() async {
        server.on("GET /workspaces/files/content", text("one", revision: "r1"))
        server.on("PUT /workspaces/files/content", saved("r2"))
        let files = model()
        await files.open("a.txt")
        XCTAssertTrue(files.currentFile?.editable == true)
        files.type("a.txt", "two")
        XCTAssertTrue(files.unsaved)
        await files.save("a.txt")
        XCTAssertEqual(server.calls("PUT /workspaces/files/content").first?.body["baseRevision"] as? String, "r1")
        XCTAssertFalse(files.unsaved)
        XCTAssertEqual(files.currentFile?.revision, "r2")
    }

    func testAChangedFileIsNotOverwrittenWithoutTheUsersWord() async {
        server.on("GET /workspaces/files/content", text("one", revision: "r1"), text("theirs", revision: "r9"))
        server.on("PUT /workspaces/files/content", Scripted.problem(409, "file_changed"), saved("r10"))
        let files = model()
        await files.open("a.txt")
        files.type("a.txt", "mine")
        await files.save("a.txt")
        XCTAssertEqual(files.currentFile?.theirs, "theirs")
        XCTAssertEqual(files.currentFile?.draft, "mine")
        await files.save("a.txt")
        XCTAssertEqual(server.calls("PUT /workspaces/files/content").count, 1)
        await files.save("a.txt", overwrite: true)
        XCTAssertEqual(server.calls("PUT /workspaces/files/content")[1].body["baseRevision"] as? String, "r9")
        XCTAssertFalse(files.currentFile?.conflicted ?? true)
    }

    func testAChangeOnTheComputerReloadsOnlyWhatHasNoEdits() async {
        server.on("GET /workspaces/files/content", text("one", revision: "r1"), text("new", revision: "r2"))
        server.on("GET /workspaces/files/detail", json: ["entry": ["name": "a.txt", "path": "a.txt", "type": "file", "revision": "r2"]])
        let files = model()
        await files.open("a.txt")
        await files.changed(.paths(["a.txt"]))
        XCTAssertEqual(files.currentFile?.text, "new")
        files.type("a.txt", "mine")
        server.on("GET /workspaces/files/detail", json: ["entry": ["name": "a.txt", "path": "a.txt", "type": "file", "revision": "r3"]])
        server.on("GET /workspaces/files/content", text("newer", revision: "r3"))
        await files.changed(.paths(["a.txt"]))
        XCTAssertEqual(files.currentFile?.draft, "mine")
        XCTAssertEqual(files.currentFile?.conflictRevision, "r3")
    }

    func testAFilePastTheLimitIsReadAndNotEdited() async {
        server.on("GET /workspaces/files/content", text("abc", revision: "r1", size: 3 << 20))
        let files = model()
        await files.open("big.log")
        XCTAssertFalse(files.currentFile?.whole ?? true)
        XCTAssertFalse(files.currentFile?.editable ?? true)
    }

    func testAnUploadAsksOnceAboutWhatIsThere() async throws {
        let folder = URL(fileURLWithPath: dir + "/up/docs")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: folder.appendingPathComponent("a"))
        try Data("bb".utf8).write(to: folder.appendingPathComponent("b"))
        server.on("POST /workspaces/uploads", Scripted.problem(409, "file_changed"), Scripted.json(["uploadId": "u1"]),
                  Scripted.json(["uploadId": "u2"]))
        server.on("PATCH /workspaces/uploads", Scripted.done)
        server.on("POST /workspaces/uploads/finish", json: ["entry": ["name": "a", "path": "a", "type": "file"]])
        let files = model()
        let task = Task { await files.upload([folder], into: "") }
        await wait("the question") { !files.clash.isEmpty }
        XCTAssertEqual(files.clash, ["docs/a"])
        files.answerClash(true)
        await task.value
        XCTAssertEqual(files.uploads.first?.done, 2)
        XCTAssertEqual(files.uploads.first?.failed, [])
        let starts = server.calls("POST /workspaces/uploads")
        XCTAssertEqual(starts.map { $0.body["overwrite"] as? Bool }, [nil, true, true])
        XCTAssertEqual(starts.first?.body["path"] as? String, "docs/a")
    }

    func testSearchSaysWhatItFound() async {
        server.on("GET /workspaces/files/search", json: ["matches": [["path": "a", "line": 3, "column": 1, "text": "x"]], "truncated": true])
        let files = model()
        await files.search("x", inNames: false, regex: true)
        XCTAssertEqual(files.matches.map(\.line), [3])
        XCTAssertTrue(files.searchTruncated)
        XCTAssertEqual(server.calls("GET /workspaces/files/search").first?.query["regex"], "true")
    }

    func testADownloadIsWrittenToTheChosenPlace() async {
        server.on("GET /workspaces/files/download", .init(headers: ["Content-Type: application/zip"], body: Data("zip!".utf8)))
        let files = model()
        let to = URL(fileURLWithPath: dir + "/out.zip")
        let problem = await files.download(CodeFileEntry(name: "src", path: "src", type: "directory"), to: to)
        XCTAssertNil(problem)
        XCTAssertEqual(try? String(contentsOf: to, encoding: .utf8), "zip!")
        XCTAssertEqual(server.calls("GET /workspaces/files/download").first?.query["as"], "zip")
    }
}
#endif
