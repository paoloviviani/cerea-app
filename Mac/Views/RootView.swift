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
            case .setup(let setup): UnderSettings(store: store) { SetupView(store: store, setup: setup) }
            case .signingIn(let server): UnderSettings(store: store) { SigningInView(store: store, server: server) }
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

/// A screen of signing in, with Settings over it when asked for. The screen stays as it was.
private struct UnderSettings<Screen: View>: View {
    let store: MacStore
    @ViewBuilder var screen: () -> Screen

    var body: some View {
        let settings = store.outsideSettings
        ZStack {
            screen()
                .disabled(settings != nil)
                .opacity(settings == nil ? 1 : 0)
                .accessibilityHidden(settings != nil)
            if let settings {
                VStack(spacing: 0) {
                    HStack {
                        Button { store.outsideSettings = nil } label: { Label(L("Back"), systemImage: "chevron.left") }
                            .buttonStyle(AppButtonStyle())
                            .keyboardShortcut(.cancelAction)
                        Spacer()
                    }
                    .padding(10)
                    Divider()
                    PageHost(store: store, page: settings, context: nil)
                }
                .background(Color.page)
            }
        }
    }
}

private struct MainWindow: View {
    @Bindable var store: MacStore

    var body: some View {
        NavigationSplitView(columnVisibility: $store.columns) {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 264, max: 380)
        } detail: {
            // Settings is over the chat or session it was opened from, which stays as it was.
            let over = store.page.flatMap { $0.area == .settings || store.pages != nil ? $0 : nil }
            ZStack {
                if over == nil || store.keptUnderSettings {
                    conversation
                        .opacity(over == nil ? 1 : 0)
                        // The message field gives the keyboard up by itself when disabled.
                        .disabled(over != nil)
                        .allowsHitTesting(over == nil)
                        .accessibilityHidden(over != nil)
                        .environment(\.coveredBySettings, over != nil)
                }
                if let over { PageHost(store: store, page: over, context: store.pages) }
            }
            // Whether there is room beside the chat: a new artifact does not take a small window over.
            .onGeometryChange(for: Bool.self) { $0.size.width >= 660 } action: { store.roomForPanel = $0 }
            // Over the panel too, which can cover the rest.
            .overlay(alignment: .top) {
                if let hint = store.hint { NoticeBar(text: hint) { store.hint = nil } }
                else if let notice = store.notice { NoticeBar(text: notice.text) { store.actions.dismissNotice() } }
                else if let notice = store.agents.notice {
                    NoticeBar(text: notice.text) { store.agentsActions?.dismissNotice() }
                }
            }
            .frame(minWidth: 320)
        }
        .overlay {
            McpAppFullScreen(store: store)
                .opacity(store.keptUnderSettings ? 0 : 1)
                .disabled(store.keptUnderSettings)
                .allowsHitTesting(!store.keptUnderSettings)
        }
        // Another page takes the chat's place: what its tools showed is closed.
        .onChange(of: (store.page == nil || store.keptUnderSettings) && store.openHead == nil) { _, chat in
            if !chat { store.apps.closeAll() }
        }
        .codeSheets(store)
        .sheet(isPresented: $store.waitingShown) { WaitingSheet(store: store).environment(store) }
        .sheet(isPresented: Binding(get: { store.agents.start != nil },
                                    set: { if !$0, store.agents.start != nil { store.agentsActions?.cancelStart() } })) {
            NewSessionSheet(store: store).environment(store)
        }
        .environment(\.showArtifact) { store.show($0) }
        .modifier(ChatQuestions(store: store))
        .modifier(PaletteSheet(store: store))
        .modifier(ComputerLeftoversQuestion(store: store))
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { store.goBack() } label: { Label(L("Back"), systemImage: "chevron.left") }
                    .help(L("Back (⌘[)")).disabled(!store.canGoBack)
                Button { store.goForward() } label: { Label(L("Forward"), systemImage: "chevron.right") }
                    .help(L("Forward (⌘])")).disabled(!store.canGoForward)
            }
            ToolbarItem(placement: .navigation) {
                Button { store.newChat() } label: { Label(L("New Chat"), systemImage: "square.and.pencil") }
                    .help(L("New Chat (⌘N)"))
            }
            if store.agents.ready {
                ToolbarItem(placement: .navigation) {
                    Button { store.startSession() } label: { Label(L("New Coding Session"), systemImage: "apple.terminal") }
                        .help(L("New Coding Session (⇧⌘N)"))
                }
            }
        }
        // The buttons answer it; Escape is "Cancel".
        .confirmationDialog(L("A PDF has changes that are not saved."),
                            isPresented: Binding(get: { store.leaving.asking }, set: { _ in })) {
            Button(L("Save")) { store.leaving.save() }
            Button(L("Discard"), role: .destructive) { store.leaving.discard() }
            Button(L("Cancel"), role: .cancel) { store.leaving.cancel() }
        } message: {
            Text(L("Save them as a new version of the file?"))
        }
        .confirmationDialog(L("Delete this session?"),
                            isPresented: Binding(get: { store.confirmingSessionDelete != nil },
                                                 set: { if !$0 { store.confirmingSessionDelete = nil } }),
                            presenting: store.confirmingSessionDelete) { ref in
            Button(L("Delete"), role: .destructive) { store.deleteSession(ref) }
        } message: { ref in
            Text(L("“\(store.sessionTitle(ref))” is deleted for good on the computer too, also for the agent in a terminal, with its transcript and any files attached to it. Other files on the computer stay."))
        }
    }

    /// The chat or session, with the page, changes or session beside it.
    private var conversation: some View {
        SidePanel(shown: panelShown, fills: store.panel != nil && store.artifactFills,
                  wide: store.panel != nil || store.openHead != nil) {
            Group {
                if store.openHead != nil { AgentSessionView(store: store, place: .window) }
                else { ChatDetail(store: store) }
            }
        } panel: {
            if let content = store.panel {
                FilePanel(store: store, content: content)
            } else if store.openHead != nil {
                if let session = store.session(in: .window) { SessionWorkbench(store: store, session: session) }
            } else {
                AgentSessionView(store: store, place: .beside)
            }
        }
    }

    private var panelShown: Bool {
        store.panel != nil || (store.openHead != nil ? store.agentChanges != nil || store.code.tab != nil
                               : store.besideHead != nil)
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
    /// Settings is over the chat or session, which puts nothing in the title bar meanwhile.
    @Entry var coveredBySettings = false
    @Entry var showArtifact: (ArtifactState) -> Void = { _ in }
}

/// The open panel for attachments, used by the composer and the menu. `session` is one beside a chat;
/// else it is what the window shows.
@MainActor
func pickFiles(_ store: MacStore, session: AgentRef? = nil) {
    // They go to a message that has to be seen.
    store.artifactFills = false
    store.page = nil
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
