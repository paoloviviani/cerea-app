import AppKit
import CereaCore
import Observation

/// A message a tool's page suggests, shown above the message box and never written into it.
struct McpAppSuggestion: Equatable {
    var chat: String?
    var from: String
    var text: String
}

/// One tool's page on screen: its session and its web view. Kept while its chat is open, so that
/// scrolling past it does not load it again.
@MainActor @Observable
final class McpAppView {
    let session: McpAppSession
    /// Nil until it is made, and again once the page is closed.
    private(set) var web: SealedWebView?
    /// The web view could not be made.
    private(set) var failed = false
    @ObservationIgnored private var making = false
    @ObservationIgnored private var made = -1

    init(session: McpAppSession) { self.session = session }

    static var canSeal: Bool {
        SealedPolicy.canSeal(webRTCSwitch: SealedWebView.hasWebRTCSwitch, hostList: SealedWebView.hasHostList)
    }

    /// Brings the web view to what the session says. Called again whenever that changes.
    func sync() async {
        guard Self.canSeal else { return }
        await session.load()
        if session.phase != .ready || made != session.generation { closeWeb() }
        guard session.phase == .ready, web == nil, !making, let document = session.document else { return }
        making = true
        defer { making = false }
        let generation = session.generation
        let session = session
        let view = try? await SealedWebView.make(html: document, policy: session.policy, app: { text, mainFrame in
            Task { @MainActor in await session.receive(text, mainFrame: mainFrame) }
        })
        guard let view else { failed = true; return }
        guard session.phase == .ready, generation == session.generation else { return view.close() }
        made = generation
        session.post = { [weak view] in view?.post($0) }
        web = view
        view.load()
    }

    private func closeWeb() {
        web?.close()
        web = nil
    }

    func close() {
        session.close()
        closeWeb()
    }
}

@MainActor @Observable
final class McpAppViews {
    /// The page that fills the window.
    private(set) var fullScreen: String?
    private(set) var suggestion: McpAppSuggestion?
    @ObservationIgnored private var views: [String: McpAppView] = [:]
    @ObservationIgnored private var gate = McpAppSuggestionGate()

    /// The page of a call, made once. `chat`: the one it is shown in.
    func view(_ app: LiveApp, chat: String?, make: (LiveApp) -> McpAppSession?) -> McpAppView? {
        if let held = views[app.id], held.session.app == app { return held }
        views[app.id]?.close()
        guard let session = make(app) else { return nil }
        session.suggest = { [weak self] text, server in
            guard let self, self.gate.allow(at: Date()) else { return false }
            self.suggestion = McpAppSuggestion(chat: chat, from: server, text: text)
            return true
        }
        let view = McpAppView(session: session)
        views[app.id] = view
        return view
    }

    subscript(id: String) -> McpAppView? { views[id] }

    /// One page at a time has the window.
    func setFullScreen(_ id: String, _ on: Bool, byUser: Bool) {
        if on, let other = fullScreen, other != id { views[other]?.session.setFullScreen(false, byUser: false) }
        if byUser { views[id]?.session.setFullScreen(on, byUser: true) }
        if on { fullScreen = id } else if fullScreen == id { fullScreen = nil }
    }

    func dismissSuggestion() { suggestion = nil }

    func closeAll() {
        for view in views.values { view.close() }
        views = [:]
        fullScreen = nil
        suggestion = nil
        gate = McpAppSuggestionGate()
    }
}
