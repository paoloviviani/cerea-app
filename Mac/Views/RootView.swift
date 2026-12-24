import CereaCore
import SwiftUI
import UniformTypeIdentifiers

struct MacRootView: View {
    @Bindable var store: MacStore
    @AppStorage("textSize", store: AppDefaults.current) private var textSize = TextSize.normal.rawValue
    @AppStorage("appearance", store: AppDefaults.current) private var appearance = "system"

    var body: some View {
        Group {
            switch store.phase {
            case .setup(let setup): SetupView(store: store, setup: setup)
            case .signingIn(let server): SigningInView(store: store, server: server)
            case .signedIn: MainWindow(store: store)
            }
        }
        .environment(store)
        .environment(\.textScale, (TextSize(rawValue: textSize) ?? .normal).scale)
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .tint(.brand)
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
        NavigationSplitView(columnVisibility: $store.columns) {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 264, max: 380)
        } detail: {
            Group {
                if store.openHead != nil { AgentSessionView(store: store, place: .window) }
                else { ChatDetail(store: store) }
            }
            // With an inspector, a pane whose content can't shrink pushes the window's content past its
            // edges: each pane takes the size it is given, whatever is in it.
            .frame(minWidth: 320, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .overlay(alignment: .top) {
                if let hint = store.hint { NoticeBar(text: hint) { store.hint = nil } }
                else if let notice = store.notice { NoticeBar(text: notice.text) { store.actions.dismissNotice() } }
                else if let notice = store.agents.notice {
                    NoticeBar(text: notice.text) { store.agentsActions?.dismissNotice() }
                }
            }
            // The Changes of the session, or the session followed beside the chat.
            .inspector(isPresented: inspecting) {
                Group {
                    if store.openHead != nil {
                        if let changes = store.agentChanges { ChangesView(store: store, changes: changes) }
                    } else if store.besideHead != nil {
                        AgentSessionView(store: store, place: .beside)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .inspectorColumnWidth(min: 300, ideal: 420, max: 760)
                .environment(store)
            }
        }
        .sheet(isPresented: Binding(get: { store.agents.start != nil },
                                    set: { if !$0, store.agents.start != nil { store.agentsActions?.cancelStart() } })) {
            NewSessionSheet(store: store).environment(store)
        }
        .environment(\.showArtifact) { store.shownArtifact = $0 }
        .sheet(item: $store.shownArtifact) { artifact in
            ArtifactSheet(artifact: artifact) { store.shownArtifact = nil }.environment(store)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { store.newChat() } label: { Label(L("New Chat"), systemImage: "square.and.pencil") }
                    .help(L("New Chat (⌘N)"))
            }
            if store.agents.ready {
                ToolbarItem(placement: .navigation) {
                    Button { store.startSession() } label: { Label(L("New Session"), systemImage: "plus.square.on.square") }
                        .help(L("New Session (⇧⌘N)"))
                }
            }
        }
        .confirmationDialog(L("Delete this chat?"),
                            isPresented: Binding(get: { store.confirmingDelete != nil },
                                                 set: { if !$0 { store.confirmingDelete = nil } }),
                            presenting: store.confirmingDelete) { id in
            Button(L("Delete"), role: .destructive) { store.actions.delete(id) }
        } message: { id in
            Text(L("“\(store.sidebar.chats.first { $0.id == id }?.title ?? "")” will be deleted on all your devices."))
        }
        .confirmationDialog(L("Delete this session?"),
                            isPresented: Binding(get: { store.confirmingSessionDelete != nil },
                                                 set: { if !$0 { store.confirmingSessionDelete = nil } }),
                            presenting: store.confirmingSessionDelete) { ref in
            Button(L("Delete"), role: .destructive) { store.deleteSession(ref) }
        } message: { ref in
            Text(L("“\(store.sessionTitle(ref))” and its transcript will be deleted. Files on the computer stay."))
        }
    }

    private var inspecting: Binding<Bool> {
        Binding(get: { store.openHead != nil ? store.agentChanges != nil : store.besideHead != nil },
                set: { shown in
                    guard !shown else { return }
                    if store.openHead == nil { store.closeBeside() }
                    else if store.agentChanges != nil { store.agentsActions?.showChanges(nil) }
                })
    }
}

private struct NoticeBar: View {
    let text: String
    let close: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.danger)
            Text(verbatim: text).textFont(12).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            IconButton(symbol: "xmark", label: L("Dismiss"), size: 9, action: close)
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .card(radius: Radius.md)
        .shadow(color: .black.opacity(0.1), radius: 8, y: 2)
        .padding(.top, 10).padding(.horizontal, 24)
    }
}

extension EnvironmentValues {
    @Entry var showArtifact: (ArtifactState) -> Void = { _ in }
}

/// The open panel for attachments, used by the composer and the menu. `session` is one beside a chat;
/// else it is what the window shows.
@MainActor
func pickFiles(_ store: MacStore, session: AgentRef? = nil) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.prompt = L("Attach")
    // The chat or session it was asked for, on the chat window even from Settings.
    let chat = store.selection
    let target = session ?? store.openHead?.ref
    let done: (NSApplication.ModalResponse) -> Void = { response in
        guard response == .OK else { return }
        if let target {
            store.attach(panel.urls, to: target)
        } else {
            if store.selection != chat || store.openHead != nil { store.select(chat) }
            store.attach(panel.urls)
        }
    }
    let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(MacDelegate.mainWindow) == true && $0.isVisible }
    if let window { panel.beginSheetModal(for: window, completionHandler: done) }
    else { panel.begin(completionHandler: done) }
}
