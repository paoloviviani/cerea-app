import AppKit
import SwiftUI

@MainActor @Observable final class Store {
    var back = 0
    var page: Int? = nil
    var canGoBack: Bool { back > 0 }
    var log: [String] = []
}
@MainActor let store = Store()

struct Later: View {
    let store: Store
    var body: some View {
        Button("Braces") { print("GOT j, disabled until later") }.keyboardShortcut("j").disabled(!store.canGoBack)
    }
}
struct Cmds: Commands {
    let store: Store
    var body: some Commands {
        CommandMenu("Chat") {
            Button("Always") { print("GOT always") }.keyboardShortcut("l")
            Button("Back") { print("GOT back") }.keyboardShortcut("[").disabled(!store.canGoBack)
            Button("Forward") { print("GOT forward") }.keyboardShortcut("]")
            Later(store: store)
        }
    }
}
struct Root: View {
    @State private var text = "typed"
    let store: Store
    var body: some View {
        NavigationSplitView { Text("side") } detail: {
            VStack { TextEditor(text: $text); Text("\(store.back)") }
                .toolbar { Button("Back") { print("GOT toolbar") }.disabled(!store.canGoBack) }
        }
        .frame(width: 700, height: 400)
        .task { await run() }
    }
    func press(_ code: UInt16, _ c: String) {
        let w = NSApp.windows.first { $0.isVisible && $0.canBecomeKey }!
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false)
        }
    }
    func items(_ when: String) {
        for i in NSApp.mainMenu?.items.first(where: { $0.title == "Chat" })?.submenu?.items ?? [] {
            print("ITEM", when, i.title, "key", i.keyEquivalent, i.keyEquivalentModifierMask.rawValue, "enabled", i.isEnabled)
        }
        for top in NSApp.mainMenu?.items ?? [] { for i in top.submenu?.items ?? [] where i.keyEquivalent == "[" || i.keyEquivalent == "]" {
            print("HOLDS", when, top.title, i.title) } }
    }
    func keys(_ when: String) async {
        for (c, s) in [(37, "l"), (33, "["), (30, "]"), (38, "j")] as [(UInt16, String)] {
            print("PRESS", when, s); press(c, s); try? await Task.sleep(for: .seconds(0.6))
        }
    }
    func run() async {
        NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(for: .seconds(2))
        items("before"); await keys("before")
        store.back = 1
        print("PRESS at once ["); press(33, "[")
        try? await Task.sleep(for: .seconds(1))
        items("after"); await keys("after")
        func refresh(_ how: String) {
            for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
                if how == "update" { m.update() }
                if how == "delegate" { print("DELEGATE", m.title, m.delegate.map { "\(type(of: $0))" } ?? "none"); m.delegate?.menuNeedsUpdate?(m) }
                if how == "open" { m.delegate?.menuWillOpen?(m); m.delegate?.menuDidClose?(m) }
            }
        }
        for how in ["update", "delegate", "open"] {
            refresh(how); items(how + " at once"); try? await Task.sleep(for: .seconds(0.3)); items(how); await keys(how)
        }
        // From a monitor, on the event itself.
        store.back = 0
        for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] { m.delegate?.menuNeedsUpdate?(m); m.update() }
        try? await Task.sleep(for: .seconds(0.5)); items("off")
        _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated { for m in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] { m.delegate?.menuNeedsUpdate?(m); m.update() } }
            return e
        }
        store.back = 1
        await keys("monitor")
        store.back = 0
        await keys("monitor off")
        if let w = NSApp.keyWindow, let t = find(w.contentView!) { w.makeFirstResponder(t); print("in", type(of: t)) }
        await keys("in the text")
        store.back = 0
        try? await Task.sleep(for: .seconds(1))
        items("off again"); await keys("off again")
        exit(0)
    }
    func find(_ v: NSView) -> NSTextView? { if let t = v as? NSTextView { return t }; for s in v.subviews { if let t = find(s) { return t } }; return nil }
}
@main struct Trial: App {
    init() { setvbuf(stdout, nil, _IONBF, 0) }
    var body: some Scene { WindowGroup { Root(store: store) }.commands { Cmds(store: store) } }
}
