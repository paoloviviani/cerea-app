#if os(macOS) || os(Linux)
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CereaCore

/// What a user does in the web interface, done through the app's engine and page models against a
/// real Cerea. Only through `scripts/real-server/run.mjs --parity`; the coding agent part also
/// needs `--agent`.
@MainActor
class ParityRealCase: XCTestCase {
    var control: URL!
    var server = ""
    /// "real": the server's own document service made the files. "stand-in": its test double.
    var documents = ""
    var dir = ""
    var chat: ChatEngine!
    var notified: [LiveNotification] = []
    private var watchdog: Watchdog?
    private var began = Date()

    struct TimedOut: Error {}

    override func setUp() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["CEREA_API_SERVER"],
              let control = environment["CEREA_API_CONTROL"].flatMap(URL.init(string:)),
              let documents = environment["CEREA_API_DOCUMENTS"] else {
            throw XCTSkip("run through scripts/real-server/run.mjs --parity")
        }
        server = address
        self.control = control
        self.documents = documents
        began = Date()
        watchdog = Watchdog(name, seconds: 420)
        dir = NSTemporaryDirectory() + "cereaparity-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        watchdog?.stop()
        chat?.suspend()
        chat = nil
        if !dir.isEmpty { try? FileManager.default.removeItem(atPath: dir) }
    }

    // MARK: The server's controls

    @discardableResult
    func ask(_ action: String, _ body: [String: Any] = [:]) async throws -> [String: Any] {
        var request = URLRequest(url: control.appendingPathComponent(action))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 120
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, action)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// What the stand-in model answers next, in every chat.
    func says(_ words: String, title: String = "A parity walk") async throws {
        try await ask("scenario", ["key": "default", "scenario": [
            "content": [words], "nonStreamContent": title, "finishReason": "stop",
        ]])
    }

    /// The model calls one tool, then says `words`.
    func calls(_ tool: String, _ arguments: [String: Any], then words: String) async throws {
        let encoded = String(decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self)
        try await ask("scenario", ["key": "default", "scenario": [
            "content": [words], "nonStreamContent": "A parity walk", "finishReason": "tool_calls",
            "toolCalls": [["id": "call-\(UUID().uuidString.prefix(8))", "name": tool, "arguments": encoded]],
        ]])
    }

    // MARK: The app

    func wait(_ what: String, _ seconds: Double = 30, file: StaticString = #filePath, line: UInt = #line,
              _ check: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !check() {
            if Date() > end {
                XCTFail("waited \(Int(seconds)) s for: \(what); notice \(String(describing: chat?.state.notice)), "
                    + "last \(String(describing: chat?.state.transcript.messages.last))", file: file, line: line)
                throw TimedOut()
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        step(what)
    }

    func step(_ what: String) {
        print(String(format: "parity: %5.1f s  ", Date().timeIntervalSince(began)) + what)
    }

    func launch() {
        var live = LiveEnvironment(directory: dir, downloads: dir + "/downloads", deviceName: "Test computer",
                                   preferences: MemoryPreferences()) { url in
            let browser = Process()
            browser.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CEREA_SIGNIN_BROWSER"] ?? "")
            browser.arguments = [url.absoluteString, "allow"]
            try? browser.run()
        }
        live.appName = "Cerea core test"
        live.notify = { [unowned self] in notified.append($0) }
        chat = ChatEngine(environment: live)
    }

    /// Signed in, as the app is after its first run.
    @discardableResult
    func signIn() async throws -> PageContext {
        launch()
        chat.submitServer(server)
        try await wait("signed in", 60) {
            chat.state.phase == .signedIn && chat.state.sidebar.phase == .loaded && !chat.state.composer.models.isEmpty
        }
        let context = try XCTUnwrap(chat.pages)
        try await wait("what the server offers is known") { context.revision >= 2 }
        return context
    }

    var messages: [LiveMessage] { chat.state.transcript.messages }
    var lastBlocks: [LiveBlock] { messages.last { $0.role == .assistant }?.blocks ?? [] }

    func text(_ message: LiveMessage?) -> String {
        (message?.blocks ?? []).compactMap { if case .markdown(let text) = $0 { text } else { nil } }.joined()
    }

    var reply: String { text(messages.last { $0.role == .assistant }) }

    /// Sends in the open chat (or a new one) and waits for the reply to end, saying yes to what asks.
    func send(_ message: String, expecting: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        XCTAssertTrue(chat.send(message), "sent: \(message)", file: file, line: line)
        var answered: Set<String> = []
        try await wait("answered \(message)", 60, file: file, line: line) {
            for block in lastBlocks {
                if case .ask(let card) = block, card.status == .open, !answered.contains(card.id),
                   let allow = card.actions.first(where: { $0.role == .primary }) {
                    answered.insert(card.id)
                    chat.answer(card.id, action: allow.id, values: [:])
                }
            }
            return !chat.state.composer.streaming && messages.last?.role == .assistant && reply.contains(expecting)
        }
    }

    /// The files under the last reply, as the cards show them.
    var cards: [LiveFile] {
        lastBlocks.flatMap { block -> [LiveFile] in
            switch block {
            case .files(let files), .images(let files): files
            default: []
            }
        }
    }

    var toolResults: String {
        lastBlocks.compactMap { if case .tool(let tool) = $0 { "\(tool.name) \(tool.state) \(tool.result ?? "")" } else { nil } }
            .joined(separator: "\n")
    }

    // MARK: Office files

    /// The names inside a zip container (an Office file), read with the system's unzip.
    func entries(of file: URL) throws -> [String] {
        String(decoding: try run("/usr/bin/unzip", ["-Z1", file.path]), as: UTF8.self).split(separator: "\n").map(String.init)
    }

    func part(_ name: String, of file: URL) throws -> String {
        // unzip reads [ ] as a pattern.
        String(decoding: try run("/usr/bin/unzip", ["-p", file.path, name.replacingOccurrences(of: "[", with: "[[]")]), as: UTF8.self)
    }

    private func run(_ path: String, _ arguments: [String]) throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }

    /// A whole docx with `words` in its text; with the stand-in, what the stand-in makes.
    func checkDocx(_ file: URL, holds words: [String], _ line: UInt = #line) throws {
        let data = try Data(contentsOf: file)
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4b, 0x03, 0x04], "a zip container", line: line)
        guard documents == "real" else { return }
        let names = try entries(of: file)
        XCTAssertTrue(names.contains("[Content_Types].xml") && names.contains("word/document.xml"), "\(names)", line: line)
        XCTAssertTrue(try part("[Content_Types].xml", of: file).contains("wordprocessingml.document.main+xml"), line: line)
        let body = try part("word/document.xml", of: file)
        for word in words { XCTAssertTrue(body.contains(word), "\(word) in the document: \(body.suffix(1500))", line: line) }
    }
}

/// a. A file the assistant makes with the server's document tool.
@MainActor
final class ParityRealATests: ParityRealCase {
    func testAWordFileMadeByTheAssistantIsACardThatOpensAsWord() async throws {
        try await signIn()
        let spec: [String: Any] = ["title": "Quarterly sales", "blocks": [
            ["type": "heading", "level": 1, "text": "Quarterly sales"],
            ["type": "paragraph", "text": "Marmalade sold well."],
            ["type": "table", "header": ["Jar", "Units"], "rows": [["Orange", "42"], ["Quince", "17"]]],
        ]]
        try await calls("doc_create", ["format": "docx", "spec": spec, "file_name": "sales.docx"], then: "I made the report.")
        try await send("Make me a Word file of the sales", expecting: "I made the report.")
        step("tools: \(toolResults.prefix(600))")
        try await wait("the file is a card under the reply") { cards.contains { $0.name.hasSuffix(".docx") } }
        let card = try XCTUnwrap(cards.first { $0.name.hasSuffix(".docx") })
        XCTAssertEqual(card.name, "sales.docx")
        XCTAssertEqual(card.mime, "application/vnd.openxmlformats-officedocument.wordprocessingml.document")
        XCTAssertNotNil(card.ref, "it can be opened and saved")
        XCTAssertFalse(card.withheld)
        XCTAssertNotNil(chat.state.transcript.items.file("sales.docx"), "the panel lists it too")
        XCTAssertEqual(cards.filter { $0.name == "sales.docx" }.count, 1, "one card: \(cards)")

        // Open (the app's own copy) and Save.
        let opened = await chat.fetch(card)
        let file = try XCTUnwrap(opened, "\(String(describing: chat.state.notice))")
        XCTAssertEqual(file.lastPathComponent, "sales.docx")
        try checkDocx(file, holds: ["Quarterly sales", "Marmalade sold well.", "Quince"])
        let saved = URL(fileURLWithPath: dir + "/saved.docx")
        let done = await chat.save(card, to: saved)
        XCTAssertTrue(done)
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: file))
        step("a \(try Data(contentsOf: saved).count) byte docx downloaded (\(documents) document service)")

        // It is still a card when the chat is read again.
        let id = try XCTUnwrap(chat.state.openID)
        chat.open(nil)
        chat.open(id)
        try await wait("the card after reading the chat again") {
            chat.state.openID == id && chat.state.transcript.phase == .ready && cards.contains { $0.name == "sales.docx" && $0.ref != nil }
        }

        // A second call under the same name is a new version of that file.
        var changed = spec
        changed["blocks"] = [["type": "paragraph", "text": "Quince sold better."]]
        try await calls("doc_create", ["format": "docx", "spec": changed, "file_name": "sales.docx"], then: "I made it again.")
        try await send("Make it shorter", expecting: "I made it again.")
        try await wait("two versions in the panel") { chat.state.transcript.items.file("sales.docx")?.versions.count == 2 }
        let second = try XCTUnwrap(cards.first { $0.name == "sales.docx" })
        let again = await chat.fetch(second)
        try checkDocx(try XCTUnwrap(again), holds: ["Quince sold better."])
    }

    func testASpreadsheetAndAHtmlArtifact() async throws {
        try await signIn()
        let sheet: [String: Any] = ["title": "Jars", "sheets": [["name": "Jars", "rows": [["Jar", "Units"], ["Orange", 42]]]]]
        try await calls("doc_create", ["format": "xlsx", "spec": sheet, "file_name": "jars.xlsx"], then: "Here is the sheet.")
        try await send("Make me a spreadsheet", expecting: "Here is the sheet.")
        step("tools: \(toolResults.prefix(600))")
        try await wait("the sheet is a card") { cards.contains { $0.name.hasSuffix(".xlsx") } }
        let card = try XCTUnwrap(cards.first { $0.name.hasSuffix(".xlsx") })
        let fetched = await chat.fetch(card)
        let file = try XCTUnwrap(fetched)
        if documents == "real" {
            let names = try entries(of: file)
            XCTAssertTrue(names.contains("xl/workbook.xml"), "\(names)")
        }

        // A CSV file from the chat's code tool is not made here: the code runs in the web page.
        chat.open(nil)
        chat.selectModel("test-org/artifact-tool")
        try await calls("artifact", ["command": "create", "identifier": "page", "type": "html", "title": "A page",
                                     "content": "<!doctype html><h1>Jam</h1>"], then: "Here is the page.")
        try await send("Make a page", expecting: "Here is the page.")
        try await wait("an artifact card") { lastBlocks.contains { if case .artifact = $0 { true } else { false } } }
        let artifact = try XCTUnwrap(lastBlocks.compactMap { if case .artifact(let a) = $0 { a } else { nil } }.first)
        XCTAssertEqual(artifact.kind, "html")
        XCTAssertEqual(artifact.title, "A page")
        XCTAssertTrue(artifact.content.contains("<h1>Jam</h1>"))
        XCTAssertTrue(artifact.complete)
        XCTAssertEqual(chat.state.transcript.items.artifact("page")?.versions.count, 1)

        chat.open(nil)
        chat.selectModel("test-org/artifact-tool")
        try await calls("artifact", ["command": "create", "identifier": "figures", "type": "table", "title": "Figures",
                                     "content": "Jar,Units\nOrange,42\n"], then: "Here are the figures.")
        try await send("Make a table", expecting: "Here are the figures.")
        step("table tool: \(toolResults.prefix(300)) blocks \(lastBlocks)".prefix(500).description)
    }
}

/// b. Artifacts: editing by hand, saving, conflicts, export.
@MainActor
final class ParityRealBTests: ParityRealCase {
    private var made: String { chat.state.transcript.chatID ?? "" }

    private func make(_ identifier: String, _ type: String, _ content: String) async throws {
        chat.open(nil)
        chat.selectModel("test-org/artifact-tool")
        try await calls("artifact", ["command": "create", "identifier": identifier, "type": type, "title": identifier,
                                     "content": content], then: "Made \(identifier).")
        try await send("Make \(identifier)", expecting: "Made \(identifier).")
        try await wait("\(identifier) can be edited") {
            chat.state.openID == made && chat.state.transcript.items.editable(identifier) != nil
        }
    }

    private func latest(_ identifier: String) -> ArtifactVersion? { chat.state.transcript.items.artifact(identifier)?.latest }

    func testEditingSavingAndAConflict() async throws {
        let context = try await signIn()
        try await make("notes", "markdown", "# Notes\n\nFirst line.\n")
        let chatID = made
        let first = try XCTUnwrap(chat.state.transcript.items.editable("notes"))

        let editor = DocumentEditor(context, conversation: chatID, identifier: "notes", version: first)
        editor.changed = { [unowned self] in chat.reread() }
        // A second window on the same version.
        let other = DocumentEditor(context, conversation: chatID, identifier: "notes", version: first)

        editor.text = "# Notes\n\nEdited by hand.\n"
        XCTAssertTrue(editor.dirty)
        let saved = await editor.save()
        XCTAssertTrue(saved, "\(editor.state)")
        XCTAssertEqual(editor.base, 2)
        try await wait("version 2 is in the chat") { latest("notes")?.number == 2 && latest("notes")?.content == editor.text }
        XCTAssertTrue(lastBlocks.contains { if case .markdown = $0 { true } else { false } })
        XCTAssertTrue(messages.flatMap(\.blocks).contains { if case .edited(let a) = $0 { a.identifier == "notes" && a.version == 2 } else { false } },
                      "the chat says the user edited it: \(messages.flatMap(\.blocks))")

        // Another save from the same session is the same version.
        editor.text += "More.\n"
        let again = await editor.save()
        XCTAssertTrue(again, "\(editor.state)")
        try await wait("the same version holds it") { latest("notes")?.content.contains("More.") == true }
        XCTAssertEqual(latest("notes")?.number, 2)
        _ = await editor.close(saving: true)

        other.text = "# Notes\n\nTyped in the other window.\n"
        let refused = await other.save()
        XCTAssertFalse(refused)
        XCTAssertEqual(other.state, .conflict)
        XCTAssertEqual(other.text, "# Notes\n\nTyped in the other window.\n", "what was typed is kept")
        XCTAssertFalse(latest("notes")?.content.contains("other window") ?? true)
        // "Keep my version": over the newest one.
        try await wait("the newest version is there to keep over") { latest("notes")?.content.contains("More.") == true }
        other.keepMine(on: try XCTUnwrap(latest("notes")))
        XCTAssertEqual(other.state, .editing)
        let kept = await other.save()
        XCTAssertTrue(kept, "\(other.state)")
        chat.reread()
        try await wait("kept mine is version 3") { latest("notes")?.number == 3 && latest("notes")?.content.contains("other window") == true }
        _ = await other.close(saving: true)

        // Export.
        let client = context.client
        let number = try XCTUnwrap(latest("notes")?.number)
        let word = try await client.exportDocument(conversation: chatID, identifier: "notes", version: number, format: "docx")
        let file = URL(fileURLWithPath: dir + "/notes.docx")
        try word.write(to: file)
        try checkDocx(file, holds: ["Typed in the other window."])
        let pdf = try await client.exportDocument(conversation: chatID, identifier: "notes", version: number, format: "pdf")
        XCTAssertEqual(String(decoding: pdf.prefix(5), as: UTF8.self), "%PDF-", "\(pdf.count) bytes")
        step("exported \(word.count) bytes of Word and \(pdf.count) of PDF")

        // "Save as Word file in this chat".
        let name = try await client.makeDocumentFile(conversation: chatID, identifier: "notes", version: number,
                                                     message: try XCTUnwrap(latest("notes")?.messageID))
        XCTAssertTrue(name.hasSuffix(".docx"), name)
        chat.reread()
        try await wait("the Word file is in the chat") { chat.state.transcript.items.file(name) != nil }
        XCTAssertTrue(messages.flatMap(\.blocks).contains {
            if case .files(let files) = $0 { files.contains { $0.name == name && $0.ref != nil } } else { false }
        }, "a card for \(name): \(messages.flatMap(\.blocks))")
    }

    func testTheAssistantTakesTheTurnAndATableExports() async throws {
        let context = try await signIn()
        try await make("figures", "table", "Jar,Units\nOrange,42\n")
        let chatID = made
        let version = try XCTUnwrap(chat.state.transcript.items.editable("figures"))
        let sheet = try await context.client.tableSpreadsheet(content: version.content, title: "Figures")
        XCTAssertEqual(Array(sheet.prefix(2)), [0x50, 0x4b], "\(sheet.count) bytes")
        if documents == "real" {
            let file = URL(fileURLWithPath: dir + "/figures.xlsx")
            try sheet.write(to: file)
            XCTAssertTrue(try entries(of: file).contains("xl/workbook.xml"))
        }

        // Unsaved words while the assistant rewrites the document.
        let editor = DocumentEditor(context, conversation: chatID, identifier: "figures", version: version)
        editor.changed = { [unowned self] in chat.reread() }
        editor.start(every: .milliseconds(200))
        editor.text = "Jar,Units\nOrange,43\n"
        try await ask("scenario", ["key": "default", "scenario": [
            "content": ["Rewritten."], "finishReason": "tool_calls", "initialDelayMs": 1500,
            "toolCalls": [["id": "call-rewrite", "name": "artifact",
                           "arguments": "{\"command\":\"rewrite\",\"identifier\":\"figures\",\"content\":\"Jar,Units\\nQuince,7\\n\"}"]],
        ]])
        XCTAssertTrue(chat.send("Rewrite it"))
        try await wait("the assistant takes the turn: saved and locked", 20) { editor.state == .locked }
        XCTAssertFalse(editor.dirty, "what was typed went first")
        try await wait("the reply ends") { !chat.state.composer.streaming && reply.contains("Rewritten.") }
        try await wait("the editor is given back") { editor.state == .editing }
        try await wait("the assistant's version is in the chat") { latest("figures")?.content.contains("Quince,7") == true }
        editor.follow(try XCTUnwrap(latest("figures")))
        XCTAssertEqual(editor.text, latest("figures")?.content)
        XCTAssertEqual(editor.state, .editing)
        XCTAssertTrue(chat.state.transcript.items.artifact("figures")?.versions.contains { $0.content.contains("Orange,43") } == true,
                      "the words typed are a version of their own: \(String(describing: chat.state.transcript.items.artifact("figures")?.versions))")
        _ = await editor.close(saving: true)
    }
}

/// c. Projects.
@MainActor
final class ParityRealCTests: ParityRealCase {
    func testAProjectFromStartToEnd() async throws {
        let context = try await signIn()
        let list = context.keep("projects") { ProjectsModel(context) }
        await list.load()
        XCTAssertTrue(list.canManage)
        var draft = ProjectDraft(webSearch: true)
        draft.name = "Orchard"
        draft.instructions = "Speak of fruit."
        let made = await list.create(draft)
        let id = try XCTUnwrap(made, "\(String(describing: list.problem))")
        XCTAssertTrue(list.list.items.contains { $0.id == id && $0.name == "Orchard" })
        try await wait("the sidebar has the project") { chat.state.sidebar.projects.contains { $0.id == id } }

        let project = context.project(id, name: "Orchard")
        await project.load()
        XCTAssertEqual(project.phase, .loaded)
        XCTAssertTrue(project.owner && project.canShare && project.canDelete && project.canAddFiles && project.canAddNotes)
        XCTAssertEqual(project.draft.instructions, "Speak of fruit.")
        project.draft.name = "Old orchard"
        project.draft.description = "Trees"
        XCTAssertTrue(project.dirty)
        await project.save()
        XCTAssertNil(project.problem)
        XCTAssertFalse(project.dirty)
        try await wait("renamed in the sidebar") { chat.state.sidebar.projects.contains { $0.id == id && $0.name == "Old orchard" } }

        // A file and a note.
        let files = context.projectFiles(id)
        await files.load()
        let file = URL(fileURLWithPath: dir + "/pears.txt")
        try Data("Pears ripen in September.\n".utf8).write(to: file)
        files.add([file])
        try await wait("the file is in the project", 30) { files.items.contains { $0.name == "pears.txt" } }
        XCTAssertNil(files.problem)
        await files.follow()
        let added = try XCTUnwrap(files.items.first { $0.name == "pears.txt" })
        // This server has no Postgres for passages, so a file cannot be made searchable: the row says why.
        step("project file \(added.status.raw): \(added.error ?? "")")
        XCTAssertNotEqual(added.status.known, .pending)
        XCTAssertTrue(added.status.known == .ready || added.error?.isEmpty == false, "a failed file says why")
        await files.pin(added, true)
        step("pinned: \(String(describing: files.items.first { $0.id == added.id }?.pinned)) \(String(describing: files.problem))")

        let notes = context.projectNotes(id)
        await notes.load()
        XCTAssertTrue(project.hasNotes)
        let noted = await notes.add("Water on Mondays")
        XCTAssertTrue(noted, "\(String(describing: notes.problem))")
        let note = try XCTUnwrap(notes.items.first { $0.text == "Water on Mondays" })
        let changed = await notes.change(note, "Water on Fridays")
        XCTAssertTrue(changed, "\(String(describing: notes.problem))")
        XCTAssertEqual(notes.items.map(\.text), ["Water on Fridays"])
        await notes.delete(try XCTUnwrap(notes.items.first))
        XCTAssertEqual(notes.items, [])

        // A chat moved in, one started inside.
        try await says("Noted.")
        chat.open(nil)
        try await send("A chat about trees", expecting: "Noted.")
        try await wait("the chat has its id") { chat.state.openID?.hasPrefix("new-") == false }
        let moved = try XCTUnwrap(chat.state.openID)
        chat.move(moved, to: id)
        try await wait("the chat is in the project") { chat.state.sidebar.chats.first { $0.id == moved }?.projectID == id }
        for _ in 0..<40 where project.chats.items.isEmpty {
            try await Task.sleep(nanoseconds: 100_000_000)
            await project.chats.load()
        }
        XCTAssertEqual(project.chats.items.map(\.id), [moved])
        let started = await project.newChat()
        let inside = try XCTUnwrap(started, "\(String(describing: project.problem))")
        chat.open(inside)
        try await wait("the new chat is open") { chat.state.openID == inside && chat.state.transcript.phase == .ready }

        // Shared with a user, and taken back.
        let shared = await project.share(kind: "user", "Friend@Example.org")
        XCTAssertTrue(shared, "\(String(describing: project.problem))")
        let member = try XCTUnwrap(project.detail?.members.first, "\(String(describing: project.detail))")
        XCTAssertEqual(member.principal, "friend@example.org")
        await list.load()
        XCTAssertEqual(list.list.items.first { $0.id == id }?.shared, true)
        await project.unshare(member)
        XCTAssertNil(project.problem)
        XCTAssertEqual(project.detail?.members.count, 0)

        await files.remove(added)
        if files.items.contains(where: { $0.id == added.id }) {
            step("a project file can't be removed without the passage store: \(String(describing: files.problem))")
            guard case .server? = files.problem else { return XCTFail("\(String(describing: files.problem))") }
        }

        // Deleted, the chats kept. A project that holds files needs the passage store to be deleted,
        // which this server does not have: then the project stays and the server's words are shown.
        await project.delete(keepChats: true)
        if !project.deleted {
            step("a project with files can't be deleted here: \(String(describing: project.problem))")
            guard case .server? = project.problem else { return XCTFail("\(String(describing: project.problem))") }
        }
        // One without files is deleted, and its chat stays.
        var second = ProjectDraft(webSearch: true)
        second.name = "Meadow"
        let meadow = await list.create(second)
        let other = try XCTUnwrap(meadow, "\(String(describing: list.problem))")
        chat.move(moved, to: other)
        try await wait("the chat is in the second project") { chat.state.sidebar.chats.first { $0.id == moved }?.projectID == other }
        let empty = context.project(other, name: "Meadow")
        await empty.load()
        for _ in 0..<40 where empty.chats.items.isEmpty {
            try await Task.sleep(nanoseconds: 100_000_000)
            await empty.chats.load()
        }
        XCTAssertEqual(empty.chats.items.map(\.id), [moved])
        await empty.delete(keepChats: true)
        XCTAssertTrue(empty.deleted, "\(String(describing: empty.problem))")
        await list.load()
        XCTAssertFalse(list.list.items.contains { $0.id == other })
        try await wait("the chat is out of it") {
            !chat.state.sidebar.projects.contains { $0.id == other }
                && chat.state.sidebar.chats.first { $0.id == moved }.map { $0.projectID == nil } == true
        }
    }
}

/// d. Knowledge bases.
@MainActor
final class ParityRealDTests: ParityRealCase {
    func testAKnowledgeBaseFromStartToEnd() async throws {
        let context = try await signIn()
        XCTAssertTrue(context.has("knowledge"))
        let model = KnowledgePageModel(context)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        step("knowledge status \(String(describing: model.status)), readers \(model.readers.map(\.id))")
        var draft = KnowledgeBaseDraft()
        draft.name = "Recipes"
        do {
            _ = try await model.create(draft)
        } catch {
            step("a knowledge base can't be made here: \(error)")
            throw error
        }
        let id = try XCTUnwrap(model.openID)
        XCTAssertEqual(model.open?.name, "Recipes")
        model.noteDraft = "Quince jam\nBoil for an hour."
        let noted = await model.addNote()
        let file = URL(fileURLWithPath: dir + "/bread.txt")
        try Data("Knead for ten minutes.\n".utf8).write(to: file)
        await model.fill(id, files: [file], note: "")
        if noted {
            XCTAssertEqual(model.noteDraft, "")
            try await wait("both documents are listed", 30) { model.documents.count == 2 && model.uploads?.items.isEmpty == true }
            await model.follow()
            step("documents \(model.documents.map { "\($0.title): \($0.status) \($0.error ?? "")" })")
            for document in model.documents where document.status == "ready" {
                await model.readText(document.id)
                XCTAssertNotNil(model.text, "\(String(describing: model.problem))")
                model.closeText()
            }
            if let uploaded = model.documents.first(where: { $0.filename == "bread.txt" }), uploaded.hasFile == true {
                let original = await model.file(of: uploaded)
                XCTAssertEqual(try original.map { try String(contentsOf: $0, encoding: .utf8) }, "Knead for ten minutes.\n")
            }
        } else {
            // This server has no Postgres for passages: nothing can be added, and the app says so.
            step("a note can't be added here: \(String(describing: model.problem))")
            guard case .server? = model.problem else { return XCTFail("\(String(describing: model.problem))") }
            XCTAssertEqual(model.noteDraft, "Quince jam\nBoil for an hour.", "what was typed stays")
            try await wait("the file says why it was not added", 30) { model.uploads?.items.first?.failed == true }
            step("the file: \(String(describing: model.uploads?.items.first))")
            model.uploads?.stop()
        }

        // The chat can use it.
        let choices = await chat.knowledgeChoices()
        XCTAssertTrue(choices?.contains { $0.id == id && $0.name == "Recipes" } == true, "\(String(describing: choices))")

        let unknown = await model.share(kind: "user", principal: "nobody@example.org")
        XCTAssertFalse(unknown)
        XCTAssertEqual(model.problem, .server("No such user: nobody@example.org"))
        try await ask("otherUser", ["email": "friend@example.org"])
        let shared = await model.share(kind: "user", principal: "friend@example.org")
        XCTAssertTrue(shared, "\(String(describing: model.problem))")
        XCTAssertEqual(model.shares.map(\.principal), ["friend@example.org"])
        if let share = model.shares.first { await model.stopSharing(share) }
        XCTAssertEqual(model.shares.count, 0)

        if let document = model.documents.first {
            await model.remove(document: document.id)
            XCTAssertNil(model.problem)
            XCTAssertEqual(model.documents.count, 1)
        }
        let deleted = await model.delete()
        if deleted {
            XCTAssertNil(model.openID)
            await model.load()
            XCTAssertFalse(model.bases.contains { $0.id == id })
        } else {
            step("a base can't be deleted without the passage store: \(String(describing: model.problem))")
            guard case .server? = model.problem else { return XCTFail("\(String(describing: model.problem))") }
            XCTAssertEqual(model.openID, id, "it stays on screen")
        }
    }
}

/// e. Memory, skills, instructions, assistants.
@MainActor
final class ParityRealETests: ParityRealCase {
    func testMemoryAndInstructions() async throws {
        let context = try await signIn()
        let memory = MemoryPageModel(context)
        await memory.load()
        XCTAssertEqual(memory.phase, .loaded)
        try await wait("the settings are read") { memory.settings.settings != nil }
        memory.draft = "I grow quinces."
        await memory.add()
        XCTAssertNil(memory.problem)
        XCTAssertEqual(memory.memories.map(\.text), ["I grow quinces."])
        XCTAssertEqual(memory.draft, "")
        memory.edit(try XCTUnwrap(memory.memories.first))
        memory.editDraft = "I grow pears."
        await memory.saveEdit()
        XCTAssertNil(memory.editing)
        XCTAssertEqual(memory.memories.map(\.text), ["I grow pears."])
        memory.settings.change(.memory(false))
        try await wait("memory is off") { memory.settings.settings?.memoryEnabled == false && !memory.settings.saving }
        XCTAssertTrue(memory.settings.failures.isEmpty)
        let readAgain = try await context.client.settings()
        XCTAssertEqual(readAgain.memoryEnabled, false)
        memory.settings.change(.memory(true))
        try await wait("memory is on again") { memory.settings.settings?.memoryEnabled == true && !memory.settings.saving }
        await memory.delete(try XCTUnwrap(memory.memories.first).id)
        XCTAssertEqual(memory.memories, [])

        let kept = try await memory.settings.saveInstructions("Answer in haiku.")
        XCTAssertEqual(kept, "Answer in haiku.")
        let after = try await context.client.settings()
        XCTAssertEqual(after.instructions, "Answer in haiku.")
        _ = try await memory.settings.saveInstructions("")
        let cleared = try await context.client.settings()
        XCTAssertEqual(cleared.instructions ?? "", "")
    }

    func testSkills() async throws {
        let context = try await signIn()
        let skills = SkillsPageModel(context)
        await skills.load()
        XCTAssertEqual(skills.phase, .loaded)
        let content = "---\nname: jam-maker\ndescription: Makes jam.\n---\n\nBoil the fruit.\n"
        _ = try await skills.save(content, id: nil)
        let skill = try XCTUnwrap(skills.own.first { $0.name == "jam-maker" })
        XCTAssertTrue(skill.enabled)
        await skills.show(skill.id)
        XCTAssertTrue(skills.detail?.content?.contains("Boil the fruit.") == true, "\(String(describing: skills.problem))")
        _ = try await skills.save(content.replacingOccurrences(of: "Boil", with: "Simmer"), id: skill.id)
        await skills.show(skill.id)
        XCTAssertTrue(skills.detail?.content?.contains("Simmer the fruit.") == true)
        await skills.setEnabled(skill.id, false)
        XCTAssertNil(skills.problem)
        await skills.load()
        XCTAssertEqual(skills.skills.first { $0.id == skill.id }?.enabled, false)
        await skills.delete(skill.id)
        XCTAssertNil(skills.problem)
        await skills.load()
        XCTAssertFalse(skills.skills.contains { $0.id == skill.id })
    }

    func testAnAssistantUsedInAChat() async throws {
        let context = try await signIn()
        let models = ModelsPageModel(context)
        await models.load()
        XCTAssertEqual(models.phase, .loaded)
        let base = "test-org/test-model"
        XCTAssertNotNil(models.model(base))
        let saved = try await models.save(CustomModelDraft(name: "Jam helper", baseModelID: base, instructions: "Only jam."), id: nil)
        XCTAssertEqual(models.base(of: saved)?.id, base)
        let choice = saved.id
        XCTAssertTrue(choice.hasPrefix("custom:"), "the server's ids are ready to use: \(choice)")
        try await wait("the composer offers it") { chat.state.composer.models.contains { $0.id == choice && $0.name == "Jam helper" } }
        chat.open(nil)
        chat.selectModel(choice)
        XCTAssertEqual(chat.state.composer.modelID, choice)
        try await says("Jam it is.")
        try await send("What shall I make?", expecting: "Jam it is.")
        XCTAssertNil(chat.state.notice)
        XCTAssertEqual(chat.state.composer.modelID, choice, "the chat keeps the assistant")
        let id = try XCTUnwrap(chat.state.openID)
        let conversation = try await context.client.conversation(id)
        XCTAssertEqual(conversation.model, choice)
        let export = await chat.export(includeToolCalls: false)
        XCTAssertTrue(export?.markdown().contains("Jam helper") == true, "the export names it: \(export?.markdown() ?? "")")
        await models.delete(saved.id)
        XCTAssertNil(models.problem)
        XCTAssertFalse(models.assistants.contains { $0.id == saved.id })
        try await wait("the composer no longer offers it") { !chat.state.composer.models.contains { $0.id == choice } }
    }
}
#endif
