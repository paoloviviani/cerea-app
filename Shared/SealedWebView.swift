import AppKit
import CereaCore
import Network
import WebKit

/// Which of the defences are on, so that the report can say what each one stops.
struct SealedLayers: OptionSet {
    let rawValue: Int
    static let csp = SealedLayers(rawValue: 1)
    static let rules = SealedLayers(rawValue: 2)
    static let proxy = SealedLayers(rawValue: 4)
    static let guardScript = SealedLayers(rawValue: 8)
    static let webRTCOff = SealedLayers(rawValue: 16)
    /// Lockdown Mode for this web view. Not part of the sealed set: it also removes things
    /// artifacts use (WebGL, WebAssembly, some fonts). Measured on its own.
    static let lockdown = SealedLayers(rawValue: 32)
    /// `SealedPolicy.linkGuardScript`: no click on a link does anything but follow a fragment.
    static let linkGuard = SealedLayers(rawValue: 64)
    /// WebKit's private list of the hosts a web view may contact: none but the declared ones.
    static let hostList = SealedLayers(rawValue: 128)

    static let sealed: SealedLayers = [.csp, .rules, .proxy, .guardScript, .webRTCOff, .linkGuard, .hostList]
}

/// A web view with no network and nothing of Cerea's: its own non-persistent data store, its
/// content served by this object with the policy as a response header, and every navigation,
/// window, capture and download refused.
///
/// With `layers` nil it is the control: an ordinary web view, which must be able to reach the
/// listener, or the test proves nothing.
@MainActor
final class SealedWebView: NSObject, WKURLSchemeHandler, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    static let pageURL = URL(string: "\(SealedPolicy.scheme)://page/index.html")!

    /// Where the page's own load stands: `failed` if it did not arrive, `stopped` if the process
    /// that draws it ended.
    enum Progress: Equatable { case loading, loaded, failed, stopped }
    private(set) var progress = Progress.loading { didSet { progressChanged?(progress) } }
    var progressChanged: (@MainActor (Progress) -> Void)?
    private var first: WKNavigation?
    #if DEBUG
    /// For the end-to-end walk, which asks the page about itself.
    static weak var latest: SealedWebView?
    /// What happened, with the seconds since the load was asked for.
    private(set) var events: [String] = []
    private var asked = Date()
    #endif

    private func note(_ what: @autoclosure () -> String) {
        #if DEBUG
        events.append(String(format: "+%.3f s %@", Date().timeIntervalSince(asked), what()))
        #endif
    }

    /// Whether this macOS has the (private) switch that turns peer connections off.
    static var hasWebRTCSwitch: Bool {
        WKPreferences().responds(to: NSSelectorFromString("_setPeerConnectionEnabled:"))
    }

    /// Whether this macOS has the (private) list of hosts a web view may contact.
    static var hasHostList: Bool {
        WKWebViewConfiguration().responds(to: NSSelectorFromString("_setAllowedNetworkHosts:"))
    }

    private(set) var webView: WKWebView!
    private(set) var finished = false
    private(set) var toolCalls = 0
    private var allowedFirstLoad = false
    private var popups: [WKWebView] = []
    private let policy: SealedPolicy
    private let layers: SealedLayers?
    private let files: [String: (data: Data, type: String)]
    private let bridge: MCPAppBridge?

    private var isSealed: Bool { layers != nil }

    private init(policy: SealedPolicy, layers: SealedLayers?, files: [String: (data: Data, type: String)], bridge: MCPAppBridge?) {
        self.policy = policy
        self.layers = layers
        self.files = files
        self.bridge = bridge
    }

    struct SetupFailure: Error, CustomStringConvertible { let description: String }

    /// `vendor`: script files of `vendorDirectory` the page may load under `vendor/`.
    /// `recordingProxy`: the port of a proxy on this computer to use in place of the dead one, also
    /// for the control.
    static func make(html: String, policy: SealedPolicy, layers: SealedLayers? = .sealed, bridge: MCPAppBridge? = nil,
                     vendor: [String] = [], vendorDirectory: String = "", recordingProxy: Int? = nil, frame: NSRect = NSRect(x: 0, y: 0, width: 420, height: 320)) async throws -> SealedWebView {
        var files: [String: (data: Data, type: String)] = ["/index.html": (Data(html.utf8), "text/html")]
        for name in vendor {
            let data = try Data(contentsOf: URL(fileURLWithPath: vendorDirectory + "/" + name))
            files["/vendor/" + name] = (data, "text/javascript")
        }
        let view = SealedWebView(policy: policy, layers: layers, files: files, bridge: bridge)

        let configuration = WKWebViewConfiguration()
        // Never set a proxy on the default store: it would stay there for the whole app.
        configuration.websiteDataStore = layers == nil && recordingProxy == nil ? .default() : .nonPersistent()
        if let recordingProxy, let port = NWEndpoint.Port(rawValue: UInt16(recordingProxy)) {
            var proxy = ProxyConfiguration(httpCONNECTProxy: NWEndpoint.hostPort(host: "127.0.0.1", port: port))
            proxy.allowFailover = false
            configuration.websiteDataStore.proxyConfigurations = [proxy]
        }
        configuration.setURLSchemeHandler(view, forURLScheme: SealedPolicy.scheme)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = layers == nil
        configuration.preferences.isElementFullscreenEnabled = false

        if let layers {
            configuration.allowsAirPlayForMediaPlayback = false
            if layers.contains(.rules) {
                let list = try await ruleList(policy)
                configuration.userContentController.add(list)
            }
            if layers.contains(.proxy), recordingProxy == nil {
                // A proxy nothing can connect to (a multicast address refuses TCP), with no way
                // round it. Connections to this computer's own addresses do not go through it.
                // Declared hosts would need `excludedDomains`; none are declared so far.
                var proxy = ProxyConfiguration(httpCONNECTProxy: NWEndpoint.hostPort(host: "224.0.0.1", port: 9))
                proxy.allowFailover = false
                configuration.websiteDataStore.proxyConfigurations = [proxy]
            }
            if layers.contains(.linkGuard) {
                configuration.userContentController.addUserScript(
                    WKUserScript(source: SealedPolicy.linkGuardScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            }
            if layers.contains(.hostList) {
                guard let hosts = policy.networkHostAllowList else {
                    throw SetupFailure(description: "the policy's hosts cannot be listed")
                }
                if hasHostList {
                    // Private API, reached by key-value coding (which finds `_setAllowedNetworkHosts:`).
                    configuration.setValue(NSSet(array: hosts), forKey: "allowedNetworkHosts")
                }
            }
            if layers.contains(.guardScript) {
                configuration.userContentController.addUserScript(
                    WKUserScript(source: SealedPolicy.guardScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
            }
            if layers.contains(.webRTCOff), hasWebRTCSwitch {
                // Private API, reached by key-value coding: WebKit has no public switch.
                configuration.preferences.setValue(false, forKey: "peerConnectionEnabled")
            }
            if layers.contains(.lockdown) {
                configuration.defaultWebpagePreferences.isLockdownModeEnabled = true
            }
        }
        if bridge != nil {
            // The page talks to "its parent", which is itself. Only a script in a separate content
            // world, which the page cannot reach, forwards to the app.
            let world = WKContentWorld.world(name: "CereaBridge")
            configuration.userContentController.add(view, contentWorld: world, name: "mcp")
            let forward = """
            window.addEventListener('message', function(e){
              var m = e.data;
              if (m && m.jsonrpc === '2.0' && typeof m.method === 'string') {
                window.webkit.messageHandlers.mcp.postMessage(JSON.stringify(m));
              }
            });
            """
            configuration.userContentController.addUserScript(
                WKUserScript(source: forward, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        }

        let webView = WKWebView(frame: frame, configuration: configuration)
        webView.navigationDelegate = view
        webView.uiDelegate = view
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        view.webView = webView
        #if DEBUG
        latest = view
        #endif
        return view
    }

    static func ruleList(_ policy: SealedPolicy) async throws -> WKContentRuleList {
        let source = policy.contentRuleList
        let identifier = "cerea-sealed-" + String(Digest256.hex(of: Data(source.utf8)).prefix(16))
        return try await withCheckedThrowingContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: source) { list, error in
                if let list {
                    continuation.resume(returning: list)
                } else {
                    continuation.resume(throwing: SetupFailure(description: "the content rules did not compile: \(error?.localizedDescription ?? "unknown")"))
                }
            }
        }
    }

    /// Sealed, the page comes from the scheme handler. The control gets it as a plain string with no
    /// base address, so that nothing about its origin stands between it and the listener.
    func load() {
        #if DEBUG
        asked = Date()
        #endif
        note("load, view \(webView.frame.size)")
        if isSealed {
            first = webView.load(URLRequest(url: Self.pageURL))
        } else {
            first = webView.loadHTMLString(String(decoding: files["/index.html"]?.data ?? Data(), as: UTF8.self), baseURL: nil)
        }
    }

    func load(_ url: URL) { webView.load(URLRequest(url: url)) }

    func close() {
        #if DEBUG
        if Self.latest === self { Self.latest = nil }
        #endif
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
        popups.forEach { $0.stopLoading() }
        popups = []
    }

    /// The value of a script's last expression as text; nil when it failed or gave nothing.
    func evaluate(_ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script) { value, _ in
                continuation.resume(returning: value.map { "\($0)" })
            }
        }
    }

    /// Polls until `script` gives a text containing `expected`.
    func waitFor(_ script: String, contains expected: String, timeout: Double) async -> String? {
        var last: String?
        for _ in 0..<Int(timeout * 10) {
            last = await evaluate(script)
            if last?.contains(expected) == true { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return last
    }

    // MARK: Content

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, url.host == "page", let file = files[url.path] else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let headers = layers?.contains(.csp) == true
            ? policy.responseHeaders(mimeType: file.type, length: file.data.count)
            : ["Content-Type": file.type + "; charset=utf-8", "Content-Length": String(file.data.count)]
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            urlSchemeTask.didFailWithError(URLError(.badServerResponse))
            return
        }
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(file.data)
        urlSchemeTask.didFinish()
        note("served \(url.path), \(file.data.count) bytes")
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    // MARK: Refusals

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if !isSealed { return .allow }
        if navigationAction.shouldPerformDownload { return .cancel }
        // The one load the app asked for; after it, nothing navigates.
        if !allowedFirstLoad, navigationAction.request.url == Self.pageURL, navigationAction.targetFrame?.isMainFrame == true {
            allowedFirstLoad = true
            return .allow
        }
        if SealedPolicy.isFrameDocument(navigationAction.request.url,
                                        isMainFrame: navigationAction.targetFrame?.isMainFrame) { return .allow }
        return isFragmentNavigation(navigationAction) ? .allow : .cancel
    }

    /// A move within the document that is already shown, which loads nothing.
    private func isFragmentNavigation(_ action: WKNavigationAction) -> Bool {
        guard action.navigationType != .reload, let url = action.request.url, url.fragment != nil,
              let target = action.targetFrame else { return false }
        let base = String(url.absoluteString.prefix { $0 != "#" })
        return target.isMainFrame ? base == Self.pageURL.absoluteString : base == "about:srcdoc"
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        !isSealed || navigationResponse.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { note("didStartProvisionalNavigation") }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { note("didCommit") }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finished = true
        note("didFinish")
        if navigation === first { progress = .loaded }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail("didFail", navigation, error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail("didFailProvisionalNavigation", navigation, error)
    }

    private func fail(_ what: String, _ navigation: WKNavigation?, _ error: Error) {
        finished = true
        note("\(what): \(error)")
        // A navigation the page tried and was refused is not a failure of the page.
        if navigation === first { progress = .failed }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        note("webViewWebContentProcessDidTerminate")
        progress = .stopped
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if isSealed { return nil }
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popups.append(popup)
        return popup
    }

    // Without this method WebKit asks the user. Dialogs and file pickers need no method: a
    // WKWebView on macOS shows none unless the app implements them.
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        .deny
    }

    // MARK: The bridge

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "mcp", message.frameInfo.isMainFrame, let bridge, let text = message.body as? String else { return }
        switch bridge.handle(text) {
        case .reply(let reply):
            send(reply)
        case .callTool(let id, _, let argumentsJSON):
            toolCalls += 1
            // The one tool of the trial's sample app: add two numbers.
            let arguments = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8))) as? [String: Any]
            if let a = arguments?["a"] as? Int, let b = arguments?["b"] as? Int,
               abs(a) < 1_000_000, abs(b) < 1_000_000 {
                send(MCPAppBridge.toolResult(id, text: "sum: \(a + b)"))
            } else {
                send(MCPAppBridge.failure(id, code: -32602, message: "Invalid arguments"))
            }
        case .ignore:
            break
        }
    }

    private func send(_ reply: String) {
        webView.evaluateJavaScript("window.postMessage(JSON.parse(\(SealedDocuments.scriptString(reply))), '*'); 0",
                                   completionHandler: nil)
    }
}
