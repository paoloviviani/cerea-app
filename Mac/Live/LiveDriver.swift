import AppKit
import CereaCore

/// Joins the screens to `ChatEngine`: actions go in, `LiveState` comes out and is copied into the
/// store. Nothing here decides anything the engine can decide.
@MainActor
final class LiveDriver {
    let engine: ChatEngine
    private let store: MacStore
    private let system: LiveSystem
    private var files: [String: LiveFile] = [:]
    /// The account whose drafts the store holds.
    private var draftsAccount: String { get { system.preferences.string("draftsAccount") ?? "" }
                                        set { system.preferences.set(newValue, forKey: "draftsAccount") } }
    private var restored = false
    private var applying = false

    init(store: MacStore, system: LiveSystem) {
        self.store = store
        self.system = system
        var environment = LiveEnvironment(directory: system.directory, downloads: system.downloads,
                                          deviceName: Host.current().localizedName ?? "Mac",
                                          preferences: system.preferences) { system.openBrowser($0) }
        environment.notify = { system.post($0) }
        environment.diagnose = { await LiveSystem.diagnose($0) }
        engine = ChatEngine(environment: environment)

        store.sidebar = SidebarState(phase: .loading)
        store.transcript = TranscriptState()
        store.composer = ComposerState()
        store.account = AccountState(name: "", server: "")
        store.notifications = system.notificationSettings
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        store.about.version = version ?? store.about.version
        store.starters = liveStarters()
        connect()
        store.restore()
        system.start(engine: engine, store: store)
        engine.onChange = { [weak self] in self?.apply() }
        apply()
        engine.start()
    }

    private func connect() {
        var actions = MacActions()
        let engine = engine
        actions.submitServer = { engine.submitServer($0) }
        actions.cancelSetup = { engine.cancelSetup() }
        actions.reopenSignIn = { engine.reopenSignIn() }
        actions.cancelSignIn = { engine.cancelSignIn() }
        actions.switchAccount = { engine.switchAccount() }
        actions.changeServer = { engine.changeServer() }
        actions.signOut = { [weak self] in
            self?.forget()
            engine.signOut()
        }
        actions.open = { [weak self] id in
            guard let self, !applying else { return }
            engine.open(id)
            // At once, so no frame shows the chat before this one.
            apply()
        }
        actions.rename = { engine.rename($0, $1) }
        actions.move = { engine.move($0, to: $1) }
        actions.delete = { [weak self] id in
            self?.store.drafts.remove(id)
            engine.delete(id)
        }
        actions.reload = { engine.reload() }
        actions.loadEarlier = { engine.loadEarlier() }
        actions.loadMoreChats = { engine.loadMoreChats() }
        actions.search = { engine.search($0) }
        actions.dismissNotice = { engine.dismissNotice() }
        actions.send = { [weak self] text in
            let taken = engine.send(text)
            self?.apply()
            return taken
        }
        actions.stop = { engine.stop() }
        actions.retry = { engine.retry($0) }
        actions.edit = { engine.edit($0, $1) }
        actions.showBranch = { engine.showBranch($0, $1) }
        actions.answer = { engine.answer($0, action: $1, values: $2) }
        actions.selectModel = { engine.selectModel($0) }
        actions.selectEffort = { engine.selectEffort($0) }
        actions.toggleConnector = { engine.toggleConnector($0) }
        actions.attach = { [system] in engine.attach(system.typed($0)) }
        actions.attachData = { [system] data, name in
            if let url = system.temporaryFile(data, name: name) { engine.attach(system.typed([url]), temporary: true) }
        }
        actions.removeAttachment = { engine.removeAttachment($0) }
        actions.openLink = { [system] in system.openLink($0) }
        actions.openSystemNotifications = { [system] in system.openSystemNotifications() }
        actions.openFile = { [weak self] id in
            guard let self, let file = files[id] else { return }
            Task { if let url = await engine.fetch(file) { self.system.open(url) } }
        }
        actions.saveFile = { [weak self] id in
            guard let self, let file = files[id] else { return }
            system.chooseSave(ChatEngine.fileName(file.name)) { url in
                Task { _ = await engine.save(file, to: url) }
            }
        }
        actions.notificationsChanged = { [weak self] in
            guard let self else { return }
            system.save(store.notifications) { blocked in
                if self.store.notifications.blocked != blocked { self.store.notifications.blocked = blocked }
            }
        }
        store.actions = actions
    }

    /// Signing out: nothing typed stays on this Mac.
    private func forget() {
        store.drafts = Drafts()
        store.selection = nil
        store.search = ""
        draftsAccount = ""
    }

    private func apply() {
        applying = true
        defer { applying = false }
        let state = engine.state

        if !state.accountKey.isEmpty, state.accountKey != draftsAccount {
            if !draftsAccount.isEmpty { forget() }
            draftsAccount = state.accountKey
        }

        var mapping = LiveMapping()
        let phase = mapping.phase(state.phase)
        let account = AccountState(name: state.account.name, server: state.account.server, email: state.account.email)
        let connection = mapping.connection(state.connection)
        let sidebar = mapping.sidebar(state.sidebar)
        let transcript = mapping.transcript(state.transcript)
        let composer = mapping.composer(state.composer)
        files = mapping.files

        if store.account != account { store.account = account }
        if store.connection != connection { store.connection = connection }
        if store.sidebar != sidebar { store.sidebar = sidebar }

        if state.accountKey.isEmpty {
            restored = false
        } else if !restored {
            restored = true
            // The chat shown last time: its kept copy shows at once.
            if let last = store.selection {
                engine.open(last)
                return apply()
            }
        } else if state.openID != store.selection {
            follow(state.openID)
        }
        if store.transcript != transcript { store.transcript = transcript }
        if store.composer != composer { store.composer = composer }
        if store.phase != phase { store.phase = phase }
        let notice = state.notice.map { NoticeState(id: $0.id, text: LiveMapping.words($0)) }
        if store.notice != notice { store.notice = notice }
    }

    /// The engine changed which chat is shown: a new chat got its id, or the open one is gone.
    private func follow(_ id: String?) {
        if let old = store.selection, let id, old.hasPrefix("new-") {
            let typed = store.drafts[old]
            if !typed.isEmpty { store.drafts[id] = typed; store.drafts.remove(old) }
            store.renamedChats[id] = store.renamedChats[old] ?? old
        }
        store.selection = id
    }

    private func liveStarters() -> [StarterState] {
        [StarterState(id: "doc", title: L("Draft a document"), symbol: "doc.text", prompt: L("Draft a short document about ")),
         StarterState(id: "file", title: L("Analyse a file"), symbol: "doc.text.magnifyingglass", prompt: L("Analyse the attached file and ")),
         StarterState(id: "plan", title: L("Plan something"), symbol: "checklist", prompt: L("Help me plan "))]
    }
}
