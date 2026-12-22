import CereaCore
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct CereaPadApp: App {
    @StateObject private var app = AppModel()
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue
    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacDelegate.self) private var delegate
    #endif

    private var scheme: ColorScheme? { Appearance(rawValue: appearance)?.scheme }

    private var root: some View {
        RootView(app: app)
            .preferredColorScheme(scheme)
            .alert("Certificate not trusted or changed", isPresented: Binding(
                get: { app.certificateToTrust != nil }, set: { if !$0 { app.certificateToTrust = nil } }
            ), presenting: app.certificateToTrust) { u in
                Button("Cancel", role: .cancel) {}
                Button("Trust") { app.trust(u) }
            } message: { u in Text("\(u.hostKey)\n\n\(u.fingerprint)") }
    }

    var body: some Scene {
        #if os(macOS)
        Window("Cerea", id: MacDelegate.mainWindow) { root.frame(minWidth: 720, minHeight: 480) }
            .defaultSize(width: 1100, height: 760)
            .commands { AppCommands(app: app) }
        Settings {
            MacSettings(app: app).preferredColorScheme(scheme)
        }
        MenuBarExtra("Cerea", systemImage: "bubble.left.and.bubble.right") { StatusMenu(app: app) }
        #else
        WindowGroup { root }
            .commands { AppCommands(app: app) }
        #endif
    }
}

/// The menu commands (also the keyboard shortcuts of an iPad with a keyboard).
struct AppCommands: Commands {
    @ObservedObject var app: AppModel
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    private var signedIn: Bool { if case .signedIn = app.auth { return true } else { return false } }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Chat") { send(.newChat) }.keyboardShortcut("n").disabled(!signedIn)
        }
        CommandGroup(after: .textEditing) {
            Button("Search Chats") { send(.searchChats) }.keyboardShortcut("f").disabled(!signedIn)
        }
        CommandGroup(before: .toolbar) {
            Button("Refresh") { send(.refresh) }.keyboardShortcut("r").disabled(!signedIn)
        }
    }

    private func send(_ command: AppCommand) {
        app.command = command
        #if os(macOS)
        openWindow(id: MacDelegate.mainWindow)     // it may have been closed
        #endif
    }
}

#if os(macOS)
final class MacDelegate: NSObject, NSApplicationDelegate {
    static let mainWindow = "main"
    // Closing the window leaves the app in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct MacSettings: View {
    @ObservedObject var app: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        SettingsView(app: app, openWeb: { path in
            openWindow(id: MacDelegate.mainWindow)
            app.webPage = WebTarget(path: path)
        })
        .frame(width: 440, height: 420)
    }
}

struct StatusMenu: View {
    @ObservedObject var app: AppModel
    @Environment(\.openWindow) private var openWindow

    private var status: String {
        guard let server = app.server else { return "No server chosen" }
        switch app.auth {
        case .checking: return "Connecting to \(server.name)…"
        case .signedOut: return "Signed out of \(server.name)"
        case .failed: return "\(server.name) could not be reached"
        case .signedIn(let name): return name.isEmpty ? "Signed in to \(server.name)" : "\(name) on \(server.name)"
        }
    }

    var body: some View {
        Text(status)
        Divider()
        Button("Open Cerea") { openWindow(id: MacDelegate.mainWindow); NSApp.activate() }
        Button("Quit Cerea") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
#endif

struct RootView: View {
    @ObservedObject var app: AppModel

    var body: some View {
        if app.server == nil {
            ServerSetupView(store: app.servers)
        } else {
            switch app.auth {
            case .checking: ProgressView().controlSize(.large)
            case .signedOut: SignInView(app: app)
            case .failed(let m): FailedView(message: m, app: app)
            case .signedIn: MainView(app: app)
            }
        }
    }
}

struct FailedView: View {
    let message: String
    @ObservedObject var app: AppModel
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
            Text("Cerea could not be reached").font(.headline)
            Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Try again") { Task { await app.checkSession() } }.buttonStyle(.borderedProminent)
            Button("Change server") { Task { await app.changeServer() } }
        }.padding()
    }
}
