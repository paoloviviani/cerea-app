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
#endif
