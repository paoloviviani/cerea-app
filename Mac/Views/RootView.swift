import SwiftUI
import UniformTypeIdentifiers

struct MacRootView: View {
    @Bindable var store: MacStore
    @AppStorage("textSize") private var textSize = TextSize.normal.rawValue
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        Group {
            switch store.phase {
            case .setup(let setup): SetupView(store: store, setup: setup)
            case .signingIn(let server): SigningInView(store: store, server: server)
            case .signedIn: MainWindow(store: store)
            }
        }
        .environment(\.textScale, (TextSize(rawValue: textSize) ?? .normal).scale)
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .tint(.brandSolid)
        .environment(\.openURL, OpenURLAction { url in
            // Only addresses a browser or mail client answers leave the app.
            if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { store.actions.openLink(url) }
            return .handled
        })
    }
}

private struct MainWindow: View {
    @Bindable var store: MacStore

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 264, max: 380)
        } detail: {
            ChatDetail(store: store)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { store.select(nil) } label: { Label(L("New Chat"), systemImage: "square.and.pencil") }
                    .help(L("New Chat (⌘N)"))
            }
        }
        .confirmationDialog(L("Delete this chat?"),
                            isPresented: Binding(get: { store.confirmingDelete != nil },
                                                 set: { if !$0 { store.confirmingDelete = nil } }),
                            presenting: store.confirmingDelete) { id in
            Button(L("Delete"), role: .destructive) { store.actions.delete(id) }
        } message: { id in
            Text(L("“\(store.sidebar.chats.first { $0.id == id }?.title ?? "")” is deleted on all your devices."))
        }
    }
}

/// The open panel for attachments, used by the composer and the menu.
@MainActor
func pickFiles(_ store: MacStore) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.prompt = L("Attach")
    let done: (NSApplication.ModalResponse) -> Void = { if $0 == .OK { store.actions.attach(panel.urls) } }
    if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) }
    else { panel.begin(completionHandler: done) }
}
