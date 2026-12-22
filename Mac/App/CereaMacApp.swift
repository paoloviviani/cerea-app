import AppKit
import SwiftUI

@main
struct CereaMacApp: App {
    @NSApplicationDelegateAdaptor(MacDelegate.self) private var delegate
    @State private var store: MacStore
    private let driver: SampleDriver

    init() {
        let store = MacStore()
        // Sample data until the adapter to CereaCore exists.
        driver = SampleDriver(store: store)
        if PictureRunner.folder == nil { store.restore() }
        _store = State(initialValue: store)
        PictureRunner.store = store
        PictureRunner.driver = driver
    }

    var body: some Scene {
        Window("Cerea", id: MacDelegate.mainWindow) {
            MacRootView(store: store)
                .frame(minWidth: 760, minHeight: 520)
                .background(PictureHooks())
        }
        .defaultSize(width: 1180, height: 780)
        .windowToolbarStyle(.unified)
        .commands { MacCommands(store: store) }
        Settings {
            MacSettingsView(store: store)
        }
        MenuBarExtra("Cerea", systemImage: "bubble.left.and.bubble.right") {
            StatusMenu(store: store)
        }
    }
}

final class MacDelegate: NSObject, NSApplicationDelegate {
    static let mainWindow = "main"
    // Closing the window leaves the app in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if PictureRunner.folder != nil { PictureRunner.start() }
    }
}

struct StatusMenu: View {
    let store: MacStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(verbatim: "\(store.account.name) · \(store.account.server)")
        Divider()
        Button(L("Open Cerea")) { openWindow(id: MacDelegate.mainWindow); NSApp.activate() }
        Button(L("New Chat")) { openWindow(id: MacDelegate.mainWindow); NSApp.activate(); store.select(nil) }
        Divider()
        Button(L("Quit Cerea")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

struct MacCommands: Commands {
    let store: MacStore
    @AppStorage("textSize") private var textSize = TextSize.normal.rawValue
    @Environment(\.openWindow) private var openWindow

    private var signedIn: Bool { store.phase == .signedIn }

    private func show(_ then: () -> Void) {
        openWindow(id: MacDelegate.mainWindow)      // it may have been closed
        then()
    }

    private var lastReply: MessageState? { store.transcript.messages.last { $0.role == .assistant } }

    var body: some Commands {
        SidebarCommands()
        CommandGroup(replacing: .newItem) {
            Button(L("New Chat")) { show { store.select(nil) } }.keyboardShortcut("n").disabled(!signedIn)
            Button(L("Attach Files…")) { show { pickFiles(store) } }.keyboardShortcut("o").disabled(!signedIn)
        }
        CommandGroup(after: .textEditing) {
            Button(L("Search Chats")) { show { store.focusSearch += 1 } }.keyboardShortcut("f").disabled(!signedIn)
        }
        CommandGroup(before: .toolbar) {
            Button(L("Reload")) { store.actions.reload() }.keyboardShortcut("r").disabled(!signedIn)
            Divider()
            Button(L("Bigger Text")) { textSize = min(textSize + 1, TextSize.largest.rawValue) }.keyboardShortcut("+")
            Button(L("Smaller Text")) { textSize = max(textSize - 1, 0) }.keyboardShortcut("-")
            Button(L("Default Text Size")) { textSize = TextSize.normal.rawValue }.keyboardShortcut("0")
            Divider()
        }
        CommandMenu(L("Chat")) {
            Button(L("Write a Message")) { show { store.focusComposer += 1 } }.keyboardShortcut("l").disabled(!signedIn)
            Button(L("Stop Reply")) { store.actions.stop() }.keyboardShortcut(".").disabled(!store.composer.streaming)
            Button(L("Try Again")) { if let m = lastReply { store.actions.retry(m.id) } }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(lastReply == nil || store.composer.streaming)
            Button(L("Copy Last Reply")) {
                copyToPasteboard(lastReply?.text ?? "")
            }
            .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(lastReply == nil)
            Divider()
            Button(L("Previous Chat")) { show { store.step(-1) } }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option]).disabled(!signedIn)
            Button(L("Next Chat")) { show { store.step(1) } }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option]).disabled(!signedIn)
            Divider()
            Button(L("Rename…")) { show { store.renaming = store.selection } }.disabled(store.selection == nil)
            Button(L("Delete Chat…")) { show { store.confirmingDelete = store.selection } }
                .keyboardShortcut(.delete, modifiers: [.command, .shift]).disabled(store.selection == nil)
        }
    }
}
