#if DEBUG
import AppKit
import CereaCore
import SwiftUI

/// `Cerea --pictures <folder> --terminal`: leaves a session's terminal in every way there is and comes
/// back to it. After each, what is typed must reach the shell and what the shell says must show.
@MainActor
enum TerminalWalk {
    nonisolated static var asked: Bool { CommandLine.arguments.contains("--terminal") }

    private static var problems = 0

    static func run(window: NSWindow, store: MacStore) async throws {
        guard let context = SampleCode.context() else { throw Stop(what: "no sample context") }
        let shell = EchoDialer()
        store.agents = SampleAgents.agents
        store.openSession(SampleAgents.working)
        store.pages = context
        let here = model(store, context, SampleCode.folder, shell), other = model(store, context, "w-other", shell)
        store.code.tab = .terminal
        await check("first shown", window, here, shell)

        store.page = .chats
        await pause(1)
        say(store, here, "on a page")
        store.goBack()
        await check("back from a page", window, here, shell)

        store.page = .agentsStart
        await pause(1)
        store.openSession(SampleAgents.working)
        await check("the session chosen again from a page", window, here, shell)

        store.select("markdown")
        store.agentsActions?.open(nil, in: .window)
        await pause(1)
        say(store, here, "in a chat")
        store.openSession(SampleAgents.working)
        await check("back from a chat", window, here, shell)

        store.openSession(SampleAgents.approval)
        await check("another session of the folder", window, here, shell)

        // One of another folder, with a terminal of its own that has the same id.
        store.openSession(SampleAgents.failed)
        store.agentSession?.workspaceID = "w-other"
        await check("a session of another folder", window, other, shell)
        store.openSession(SampleAgents.working)
        await check("back from another folder", window, here, shell)

        // As with a server: the session is loaded, and its folder known, a moment later.
        store.page = .chats
        await pause(1)
        store.openSession(SampleAgents.working)
        store.agentSession?.workspaceID = ""
        await pause(0.05)
        store.agentSession?.workspaceID = SampleCode.folder
        await check("a folder known a moment later", window, here, shell)

        // The computer blinks.
        store.agents.computers[0].status = .offline
        await pause(0.05)
        store.agents.computers[0].status = .online
        await check("the computer was away for a moment", window, here, shell)

        // There and back without a pause.
        for _ in 0..<5 {
            store.page = .chats
            await Task.yield()
            store.goBack()
            await Task.yield()
        }
        await check("there and back at once", window, here, shell)

        store.code.tab = .artifacts
        await pause(1)
        store.code.tab = .terminal
        await check("another tab and back", window, here, shell)

        window.miniaturize(nil)
        await pause(2)
        window.deminiaturize(nil)
        await check("the window was put in the Dock", window, here, shell)

        NSApp.hide(nil)
        await pause(1)
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        await check("the app was hidden", window, here, shell)

        print("terminal: \(problems) problems")
        if problems > 0 { throw Stop(what: "the terminal did not answer") }
    }

    private struct Stop: Error { let what: String }

    private static func model(_ store: MacStore, _ context: PageContext, _ folder: String, _ shell: EchoDialer) -> TerminalsModel {
        store.code.model(context, "terminals/" + SampleAgents.laptop + "/" + folder) {
            TerminalsModel($0, computer: SampleAgents.laptop, folder: folder, dialer: shell)
        }
    }

    private static func pause(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }

    private static func say(_ store: MacStore, _ model: TerminalsModel, _ when: String) {
        print("terminal: \(when): \(model.connection("t1").state)")
    }

    private static func grid(_ view: NSView?) -> [TerminalGrid] {
        guard let view else { return [] }
        return (view as? TerminalGrid).map { [$0] } ?? view.subviews.flatMap { grid($0) }
    }

    /// Types one word without a click, as after coming back, and one after a click.
    private static func check(_ when: String, _ window: NSWindow, _ model: TerminalsModel, _ shell: EchoDialer) async {
        PictureRunner.alive()
        // The first drawing takes a while on a new runner.
        for _ in 0..<40 where grid(window.contentView).isEmpty { await pause(0.25) }
        await pause(1.5)
        let connection = model.connection("t1")
        let grids = grid(window.contentView)
        let first = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing"
        let own = grids.contains { $0 === window.firstResponder }
        guard let shown = grids.first, grids.count == 1 else {
            problems += 1
            return print("terminal: \(when): FAILED, \(grids.count) terminals in the window, \(connection.state)")
        }
        let middle = shown.superview!.convert(NSPoint(x: shown.superview!.bounds.midX, y: shown.superview!.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: middle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        await pause(0.3)
        let clicked = window.firstResponder === shown
        let word = "w\(Int.random(in: 1000...9999))"
        for character in word {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, characters: String(character),
                                                charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: 200) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
        }
        await pause(0.7)
        let screen = connection.screen
        let echoed = screen.text(from: (0, 0), to: (screen.lineCount - 1, screen.columns - 1)).contains(word)
        let typed = shell.typed.contains(word)
        let good = echoed && typed && connection.state == .live && shell.open == 1
        if !good { problems += 1 }
        print("terminal: \(when): \(good ? "ok" : "FAILED"), \(connection.state), had the keyboard \(own) (\(first)), "
            + "after a click \(clicked), typed \(typed), shown \(echoed), sockets open \(shell.open) of \(shell.made)")
    }
}

/// A shell that says back what it is told, and counts who is connected to it.
private final class EchoDialer: TerminalDialer, @unchecked Sendable {
    private let lock = NSLock()
    private var sockets: [EchoSocket] = []
    fileprivate var output: UInt64 = 0
    private var heard = ""

    func open(_ url: URL) async -> any TerminalSocket {
        let socket = EchoSocket(self)
        lock.withLock { sockets.append(socket) }
        return socket
    }
    var made: Int { lock.withLock { sockets.count } }
    var open: Int { lock.withLock { sockets.filter { !$0.closed }.count } }
    var typed: String { lock.withLock { heard } }

    fileprivate func hear(_ bytes: [UInt8]) -> Data {
        lock.withLock {
            heard += String(decoding: bytes, as: UTF8.self)
            var frame: [UInt8] = [1, 1, UInt8(ascii: "b")]
            for shift in stride(from: 56, through: 0, by: -8) { frame.append(UInt8(truncatingIfNeeded: output >> UInt64(shift))) }
            output += UInt64(bytes.count)
            return Data(frame + bytes)
        }
    }
}

private final class EchoSocket: TerminalSocket, @unchecked Sendable {
    private let shell: EchoDialer
    private let stream: AsyncStream<TerminalMessage>
    private let continuation: AsyncStream<TerminalMessage>.Continuation
    private(set) var closed = false

    init(_ shell: EchoDialer) {
        self.shell = shell
        (stream, continuation) = AsyncStream.makeStream()
    }
    func send(_ message: TerminalMessage) async throws {
        guard !closed else { throw TerminalClosed() }
        if case .bytes(let data) = message, data.first == 2 { continuation.yield(.bytes(shell.hear([UInt8](data.dropFirst(11))))) }
    }
    func receive() async throws -> TerminalMessage {
        for await message in stream { return message }
        throw TerminalClosed()
    }
    func close() { closed = true; continuation.finish() }
}
#endif
