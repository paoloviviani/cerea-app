#if DEBUG
import AppKit
import CereaCore
import SwiftUI

/// Debug builds only, for runs against a test server:
/// `--server <address>` connects to it, `--browser <program>` gets the sign-in address in place of
/// the browser, `--data <folder>` keeps everything there, and `--e2e <folder> --control <address>`
/// walks through the app, pictures its window and quits.
@MainActor
enum EndToEnd {
    nonisolated static func value(_ name: String) -> String? {
        let arguments = CommandLine.arguments
        guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static func driver(store: MacStore) -> LiveDriver {
        var preferences: DefaultsPreferences?
        if value("--data") != nil, let defaults = UserDefaults(suiteName: "org.cerea.e2e") {
            defaults.removePersistentDomain(forName: "org.cerea.e2e")
            for key in ["drafts", "selectedChat"] { UserDefaults.standard.removeObject(forKey: key) }
            preferences = DefaultsPreferences(defaults)
        }
        let system = LiveSystem(dataDirectory: value("--data"), browser: value("--browser"), preferences: preferences)
        let driver = LiveDriver(store: store, system: system)
        if let folder = value("--e2e"), let server = value("--server") {
            Task { @MainActor in
                let walk = Walk(store: store, folder: URL(fileURLWithPath: folder, isDirectory: true),
                                control: value("--control") ?? "")
                do {
                    try await walk.run(server: server)
                    print("e2e: done")
                    exit(0)
                } catch {
                    print("e2e: \(error)")
                    try? walk.picture("99-where-it-stopped")
                    exit(1)
                }
            }
        } else if let server = value("--server"), store.phase != .signedIn {
            store.actions.submitServer(server)
        }
        return driver
    }
}

@MainActor
private struct Walk {
    let store: MacStore
    let folder: URL
    let control: String

    struct Failure: Error, CustomStringConvertible { let description: String }

    private var window: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(MacDelegate.mainWindow) == true }
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }

    private func wait(_ what: String, _ seconds: Double = 60, _ check: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 10) {
            if check() { print("e2e: \(what)"); return }
            await pause(0.1)
        }
        throw Failure(description: "waited \(Int(seconds)) s for: \(what); phase \(store.phase), "
            + "connection \(store.connection), \(store.transcript.messages.count) messages")
    }

    func picture(_ name: String, sheet: Bool = false) throws {
        guard let window else { throw Failure(description: "no window") }
        try PictureRunner.capture(sheet ? window.attachedSheet ?? window : window, to: folder, name: name)
    }

    private func ask(_ action: String, _ body: [String: Any] = [:]) async throws {
        guard let url = URL(string: control + "/" + action) else { throw Failure(description: "no control address") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 150
        let (_, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(description: "control \(action) failed") }
    }

    private func answer(_ scenario: [String: Any]) async throws {
        var scenario = scenario
        scenario["nonStreamContent"] = "A walk through the app"
        try await ask("scenario", ["key": "default", "scenario": scenario])
    }

    private var replyText: String {
        store.transcript.messages.last { $0.role == .assistant }?.text ?? ""
    }

    private var blocks: [BlockState] { store.transcript.messages.flatMap(\.blocks) }

    private func send(_ text: String) {
        store.drafts[store.selection] = text
        store.send()
    }

    func run(server: String) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApp.setActivationPolicy(.regular)
        await pause(2)
        NSApp.activate(ignoringOtherApps: true)
        window?.setFrame(NSRect(x: 0, y: 40, width: 1180, height: 760), display: true)
        window?.makeKeyAndOrderFront(nil)
        try await ask("seed")

        try await wait("signed out") { if case .setup = store.phase { true } else { false } }
        await pause(1)
        try picture("01-signed-out")
        store.actions.submitServer("http://127.0.0.1:9")
        try await wait("an address with no server says so") {
            if case .setup(let setup) = store.phase { setup.problem == .unreachable } else { false }
        }
        await pause(0.5)
        try picture("02-setup-error")

        store.actions.submitServer(server)
        try await wait("signed in through the browser step", 90) {
            store.phase == .signedIn && store.sidebar.phase == .loaded && !store.sidebar.chats.isEmpty
        }
        await pause(1)
        let seeded = store.sidebar.chats.count
        print("e2e: \(seeded) chats listed")
        store.select(store.sidebar.chats.last?.id)
        try await wait("a seeded chat is shown") { store.transcript.phase == .ready && !store.transcript.messages.isEmpty }
        await pause(1.5)
        try picture("03-chats")

        store.select(nil)
        let words = (0..<60).map { "word-\($0) " }
        try await answer(["content": words, "chunkDelayMs": 250, "finishReason": "stop"])
        send("Tell me something slowly")
        try await wait("the reply is streaming") { store.composer.streaming && replyText.contains("word-5") }
        try picture("04-streaming")
        try await wait("the reply is finished") { !store.composer.streaming && replyText.contains("word-59") }
        await pause(1.5)
        try picture("05-finished")

        try await answer(["content": [], "errorStatus": 500, "errorMessage": "The model is not available."])
        send("Now fail")
        try await wait("a failed reply is shown") {
            !store.composer.streaming && blocks.contains { if case .failure = $0 { true } else { false } }
        }
        await pause(1)
        try picture("06-failed-reply")

        try await answer(["content": ["Here ", "is ", "the ", "stop ", "test. "] + words, "chunkDelayMs": 300,
                          "finishReason": "stop"])
        store.select(nil)
        send("Then stop")
        try await wait("streaming before stop") { store.composer.streaming && replyText.contains("word-2") }
        store.actions.stop()
        try await wait("stopped") {
            !store.composer.streaming && blocks.contains { if case .stopped = $0 { true } else { false } }
        }
        await pause(1)
        try picture("07-stopped")

        store.select(nil)
        let question: [String: Any] = ["questions": [["question": "Which colour?", "header": "Colour", "multiSelect": false,
                                                      "options": [["label": "Blue", "description": "Like the sea"],
                                                                  ["label": "Green", "description": "Like a field"]]]]]]
        let arguments = String(decoding: try JSONSerialization.data(withJSONObject: question), as: UTF8.self)
        try await answer(["content": [], "toolCalls": [["id": "call-1", "name": "ask_user_question", "arguments": arguments]],
                          "finishReason": "tool_calls"])
        send("Ask me")
        var asked: QuestionState?
        try await wait("a question waits for the user") {
            asked = blocks.compactMap { if case .question(let q) = $0, q.status == .open { q } else { nil } }.first
            return asked != nil
        }
        await pause(1)
        try picture("08-question")
        if let asked, let field = asked.fields.first, let allow = asked.actions.first(where: { $0.role != .deny }) {
            try await answer(["content": ["Blue it is."], "finishReason": "stop"])
            store.actions.answer(asked.id, allow.id, [field.id: ["Blue"]])
            try await wait("the answer got a reply") { replyText.contains("Blue it is.") && !store.composer.streaming }
            await pause(1)
            try picture("09-answered")
        }

        if store.composer.models.contains(where: { $0.id == "test-org/artifact-tags" }) {
            store.select(nil)
            await pause(0.5)
            store.actions.selectModel("test-org/artifact-tags")
            let page = "<!doctype html><body style=\"font:18px -apple-system;padding:30px;background:#fff;color:#123\">"
                + "<h1>A page from the assistant</h1><p id=p>Script not run</p>"
                + "<script>document.getElementById('p').textContent='Script ran in the sealed view';</script>"
            try await answer(["content": ["Here:\n\n", "<artifact identifier=\"p1\" type=\"html\" title=\"A small page\">\n",
                                          page, "\n</artifact>"], "finishReason": "stop"])
            send("Make a page")
            var made: ArtifactState?
            try await wait("an artifact card") {
                made = blocks.compactMap { if case .artifact(let a) = $0, a.complete { a } else { nil } }.first
                return made != nil && !store.composer.streaming
            }
            await pause(1)
            try picture("10-artifact-card")
            store.shownArtifact = made
            await pause(3)
            try picture("11-artifact-open", sheet: true)
            store.shownArtifact = nil
            await pause(1)
        } else {
            print("e2e: no artifact model, artifact not walked")
        }

        try await ask("down")
        try await wait("the app notices the server is gone", 90) { store.connection != .online }
        try picture("12-offline")
        // As a message sent in the moment before the app noticed.
        _ = store.actions.send("Are you there?")
        try await wait("a message that was not sent", 90) {
            blocks.contains { if case .failure(let f) = $0 { f.title != nil } else { false } }
        }
        await pause(1)
        try picture("13-not-sent")
        try await ask("up")
        try await answer(["content": ["Back again."], "finishReason": "stop"])
        if let unsent = store.transcript.messages.last(where: { $0.role == .user }) { store.actions.retry(unsent.id) }
        try await wait("try again sends it", 90) { replyText.contains("Back again.") && !store.composer.streaming }
        await pause(1.5)
        try picture("14-sent-again")

        store.actions.signOut()
        try await wait("signed out again") { if case .setup = store.phase { true } else { false } }
        await pause(1)
        try picture("15-after-sign-out")
    }
}
#endif
