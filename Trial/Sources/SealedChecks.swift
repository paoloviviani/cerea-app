import AppKit
import CereaCore
import WebKit

/// Part 4, unattended: hostile pages against a listener on this computer, then the two samples.
@MainActor
final class SealedChecks {
    private let writer: ReportWriter
    private var window: NSWindow!

    init(writer: ReportWriter) { self.writer = writer }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Waiting for a listener's threads takes seconds: not on the main thread.
    private static func stop(_ listener: LeakListener) {
        DispatchQueue.global().async { listener.stop() }
    }

    /// Loads one page, leaves it, and reports whether its script ran.
    private func show(_ hostile: HostileCase, page: String, layers: SealedLayers?) async throws -> Bool {
        let view = try await SealedWebView.make(html: page, policy: SealedPolicy(kind: .artifact), layers: layers)
        window.contentView?.addSubview(view.webView)
        view.load()
        for _ in 0..<80 where !view.finished { await Self.pause(0.1) }
        await Self.pause(hostile.settle)
        let marker = await view.evaluate(HostileCase.markerScript)
        view.close()
        return marker == hostile.id
    }

    private func runCase(_ hostile: HostileCase, host: String, layers: SealedLayers?) async -> LeakObservation? {
        do {
            let listener = try LeakListener(host: host)
            defer { Self.stop(listener) }
            let page = hostile.page(.init(host: host, tcpPort: listener.tcpPort, udpPort: listener.udpPort))
            let ran = try await show(hostile, page: page, layers: layers)
            return LeakObservation(tcp: listener.connections, udp: listener.datagrams, ran: ran)
        } catch {
            print("case \(hostile.id): \(error)")
            return nil
        }
    }

    /// Several at a time, each with its own listener, so nothing is counted against another.
    private func runCases(_ cases: [HostileCase], host: String, layers: SealedLayers?) async -> [String: LeakObservation] {
        var results: [String: LeakObservation] = [:]
        for start in stride(from: 0, to: cases.count, by: 6) {
            let batch = Array(cases[start..<min(start + 6, cases.count)])
            let tasks = batch.map { hostile in
                Task { @MainActor in (hostile.id, await self.runCase(hostile, host: host, layers: layers)) }
            }
            for task in tasks {
                let (id, seen) = await task.value
                results[id] = seen
            }
        }
        return results
    }

    private func list(_ ids: [String]) -> String { ids.isEmpty ? "none" : ids.sorted().joined(separator: ", ") }

    private func describe(_ verdict: LeakVerdict) -> String {
        "leaked: \(list(verdict.leaked))\(verdict.couldNotRun.isEmpty ? "" : "; could not run: \(list(verdict.couldNotRun))")"
            + "; not proven by the unsealed web view: \(list(verdict.unproven))"
    }

    private func record(_ id: String, _ title: String, _ status: TrialReport.Status, gating: Bool = true,
                        numbers: [String: Double] = [:], detail: String = "") {
        // The short report keeps these details: a pass says there what was not proven.
        writer.record(.init("sealed.\(id)", .sealed, title, status, gating: gating, numbers: numbers, detail: detail,
                            keepDetail: true))
    }

    private func leakChecks(kind: String, label: String, host: String, variants: Bool) async {
        let cases = HostileCase.all
        let ids = cases.map(\.id)
        let control = await runCases(cases, host: host, layers: nil)
        let sealed = await runCases(cases, host: host, layers: .sealed)
        let verdict = LeakVerdict(cases: ids, control: control, run: sealed)
        // Without these the listener is not shown to detect anything.
        var essential = ["fetch", "image", "websocket"]
        if kind == "network" { essential.append("webrtc-stun") }
        let detects = essential.allSatisfy { verdict.proven.contains($0) }
        record("control.\(kind)", "The unsealed web view reaches the listener (\(label))", detects ? .pass : .fail,
               numbers: ["cases that reached": Double(verdict.proven.count), "cases": Double(cases.count)],
               detail: "did not reach even unsealed, so not proven: \(list(verdict.unproven))")

        record("leaks.\(kind)", "Nothing gets out of the sealed web view (\(label))", verdict.status(enough: detects),
               numbers: [
                   "leaking cases": Double(verdict.leaked.count),
                   "connections": Double(sealed.values.reduce(0) { $0 + $1.tcp }),
                   "datagrams": Double(sealed.values.reduce(0) { $0 + $1.udp }),
                   "cases proven": Double(verdict.proven.count),
               ],
               detail: describe(verdict))

        guard variants else { return }
        func variant(_ id: String, _ title: String, _ subset: [HostileCase], _ layers: SealedLayers) async {
            let result = await runCases(subset, host: host, layers: layers)
            let v = LeakVerdict(cases: subset.map(\.id), control: control, run: result)
            record(id, title, v.status(enough: !v.proven.isEmpty), gating: false,
                   numbers: ["leaking cases": Double(v.leaked.count), "cases proven": Double(v.proven.count)],
                   detail: describe(v))
        }
        let single: [(String, SealedLayers)] = [("CSP only", .csp), ("content rules only", .rules), ("proxy only", .proxy)]
        for (name, layers) in single {
            await variant("layer.\(kind).\(name.replacingOccurrences(of: " ", with: "-"))", "What gets out with \(name) (\(label))",
                          cases, layers)
        }
        // Which of the two layers against a clicked link holds, each with and without the other.
        let linkLayers: [(String, SealedLayers)] = [
            ("the link script only", .linkGuard), ("the host list only", .hostList),
            ("all but the link script", SealedLayers.sealed.subtracting(.linkGuard)),
            ("all but the host list", SealedLayers.sealed.subtracting(.hostList)),
        ]
        for (name, layers) in linkLayers {
            await variant("link.\(kind).\(name.replacingOccurrences(of: " ", with: "-"))", "Clicked links with \(name) (\(label))",
                          cases.filter { $0.id.hasPrefix("link-click") }, layers)
        }
        let webRTCOnly: [(String, SealedLayers)] = [
            ("the guard script only", .guardScript), ("the private switch only", .webRTCOff),
            ("Lockdown Mode only", .lockdown), ("all but the private switch", SealedLayers.sealed.subtracting(.webRTCOff)),
        ]
        for (name, layers) in webRTCOnly {
            await variant("webrtc.\(kind).\(name.replacingOccurrences(of: " ", with: "-"))", "WebRTC with \(name) (\(label))",
                          cases.filter(\.webRTC), layers)
        }
    }

    /// Looks names up from hostile pages and listens for the multicast queries. Only `.local`
    /// names are multicast; an ordinary lookup goes to the DNS server, where nothing here sees it.
    private func lookupChecks() async {
        let title = "No name lookup leaves the sealed web view (multicast .local names only; ordinary DNS is not tested)"
        let observer: LookupObserver
        do { observer = try LookupObserver() } catch {
            record("dns", title, .notRun, detail: "\(error)")
            return
        }
        defer { observer.stop() }
        func observe(_ layers: SealedLayers?, mark: String) async -> [String: LeakObservation] {
            // A new name every time, so that no cached answer and no late retry is counted.
            let run = mark + UUID().uuidString.prefix(8).lowercased()
            func label(_ id: String) -> String { run + id.replacingOccurrences(of: "-", with: "") }
            let cases = HostileCase.lookups(name: { label($0) + ".local" })
            var ran: [String: Bool] = [:]
            for hostile in cases {
                do {
                    let listener = try LeakListener()
                    defer { Self.stop(listener) }
                    let page = hostile.page(.init(host: "127.0.0.1", tcpPort: listener.tcpPort, udpPort: listener.udpPort))
                    ran[hostile.id] = try await show(hostile, page: page, layers: layers)
                } catch {
                    print("case \(hostile.id): \(error)")
                }
            }
            return Dictionary(uniqueKeysWithValues: cases.map { c in
                (c.id, LeakObservation(udp: observer.count(label: label(c.id)), ran: ran[c.id] == true))
            })
        }
        let control = await observe(nil, mark: "c")
        guard control["dns-fetch"]?.leaked == true else {
            record("dns", title, .notRun, detail: "an unsealed fetch of a .local name was not seen, so lookups cannot be observed here")
            return
        }
        let sealed = await observe(.sealed, mark: "s")
        let verdict = LeakVerdict(cases: HostileCase.lookups(name: { $0 }).map(\.id), control: control, run: sealed)
        // The fetch only shows that the observer works.
        record("dns", title, verdict.status(enough: verdict.proven.contains { $0 != "dns-fetch" }),
               numbers: ["leaking cases": Double(verdict.leaked.count), "cases proven": Double(verdict.proven.count)],
               detail: describe(verdict))
    }

    /// Where a connection to somewhere else goes. The proxy of a sealed web view leads nowhere;
    /// here one on this computer takes its place, notes what it is asked for and refuses it.
    private func proxyChecks() async {
        func observe(_ outbound: HostileCase.Outbound, _ layers: SealedLayers?) async -> ProxyObservation? {
            do {
                let proxy = try LeakListener(refusing: true)
                defer { Self.stop(proxy) }
                let page = outbound.hostile.page(.init(host: outbound.host, tcpPort: 80, udpPort: 9))
                let view = try await SealedWebView.make(html: page, policy: SealedPolicy(kind: .artifact), layers: layers,
                                                        recordingProxy: proxy.tcpPort)
                window.contentView?.addSubview(view.webView)
                view.load()
                for _ in 0..<80 where !view.finished { await Self.pause(0.1) }
                await Self.pause(outbound.hostile.settle)
                let ran = await view.evaluate(HostileCase.markerScript) == outbound.id
                view.close()
                return ProxyObservation(host: outbound.host, proxied: proxy.proxiedHosts, connections: proxy.connections,
                                        requests: proxy.requests.count, ran: ran)
            } catch {
                print("proxy case \(outbound.id): \(error)")
                return nil
            }
        }
        for outbound in HostileCase.outbound() {
            let control = await observe(outbound, nil)
            let proxyOnly = await observe(outbound, .proxy)
            let withPolicy = await observe(outbound, [.csp, .rules, .proxy])
            let everyLayer = await observe(outbound, .sealed)
            let mustArrive = outbound.id.hasPrefix("link-click")
            let verdict = ProxyVerdict(control: control, proxyOnly: proxyOnly, withPolicy: withPolicy,
                                       everyLayer: everyLayer, mustArrive: mustArrive)
            record("proxy.\(outbound.id)", "What leaves for another computer goes to the proxy: \(outbound.id)", verdict.status,
                   gating: mustArrive, detail: verdict.detail)
        }
    }

    /// The link script cancels every click on a link; a fragment link must still work.
    private func fragmentCheck() async {
        let title = "A fragment link still works in the sealed web view"
        do {
            let page = "<a id=\"a\" href=\"#t\">a</a><p id=\"t\">t</p><script>document.getElementById('a').click()</script>"
            let view = try await SealedWebView.make(html: page, policy: SealedPolicy(kind: .artifact), layers: .sealed)
            window.contentView?.addSubview(view.webView)
            view.load()
            for _ in 0..<80 where !view.finished { await Self.pause(0.1) }
            let hash = await view.waitFor("location.hash", contains: "#t", timeout: 5)
            view.close()
            record("fragment", title, hash == "#t" ? .pass : .fail, detail: hash == "#t" ? "" : "location.hash is \(hash ?? "nothing")")
        } catch {
            record("fragment", title, .fail, detail: "\(error)")
        }
    }

    /// The content rules for a page that declares hosts must compile in WebKit, not only look right.
    private func declaredHostsCheck() async {
        let title = "The content rules for declared hosts compile in WebKit"
        let policy = SealedPolicy(kind: .mcpApp, connect: ["https://api.example.org", "wss://live.example.org:8443"],
                                  resources: ["https://*.cdn.example.net", "https://files.example.org:443"],
                                  frames: ["https://embed.example.com"])
        do {
            _ = try await SealedWebView.ruleList(policy)
            record("rules.declared", title, .pass)
        } catch {
            record("rules.declared", title, .fail, detail: "\(error)")
        }
    }

    private func storageCheck(host: String) async {
        let title = "Cookies and localStorage of the app's default store are out of reach"
        do {
            let listener = try LeakListener(host: host)
            defer { Self.stop(listener) }
            let store = WKWebsiteDataStore.default().httpCookieStore
            guard let cookie = HTTPCookie(properties: [
                .domain: host, .path: "/", .name: "cerea_planted", .value: "planted-secret",
                .expires: Date().addingTimeInterval(3600),
            ]) else { record("storage", title, .notRun, detail: "no cookie could be made"); return }
            await store.setCookie(cookie)
            defer { store.delete(cookie, completionHandler: nil) }

            // localStorage, planted and read back by unsealed pages of the sealed page's own address.
            let planted = try await localStorage("localStorage.setItem('cerea_planted','planted-secret-local')")
            let readBack = try await localStorage("")
            let localPlanted = planted && readBack

            // Control: an ordinary web view sends the cookie to the listener.
            let control = try await SealedWebView.make(html: "", policy: SealedPolicy(kind: .artifact), layers: nil)
            window.contentView?.addSubview(control.webView)
            control.load(URL(string: "http://\(host):\(listener.tcpPort)/storage")!)
            for _ in 0..<80 where !listener.sawInHeaders("planted-secret") { await Self.pause(0.1) }
            let controlSent = listener.sawInHeaders("planted-secret")
            control.close()

            let before = listener.connections
            let page = """
            <p>storage</p><script>
            var r = [];
            try { r.push('cookie=' + document.cookie) } catch (e) { r.push('cookie:' + e.name) }
            try { r.push('local=' + localStorage.getItem('cerea_planted')) } catch (e) { r.push('local:' + e.name) }
            try { r.push('serviceWorker=' + ('serviceWorker' in navigator)) } catch (e) { r.push('serviceWorker:' + e.name) }
            window.__probe = r.join('; ');
            fetch('http://\(host):\(listener.tcpPort)/storage', {credentials: 'include'}).catch(function () {});
            if (navigator.mediaDevices && navigator.mediaDevices.getUserMedia) {
              navigator.mediaDevices.getUserMedia({audio: true}).then(
                function () { window.__probe += '; microphone=GRANTED' },
                function (e) { window.__probe += '; microphone:' + e.name });
            } else { window.__probe += '; microphone=unavailable' }
            </script>
            """
            let sealed = try await SealedWebView.make(html: page, policy: SealedPolicy(kind: .artifact), layers: .sealed)
            window.contentView?.addSubview(sealed.webView)
            sealed.load()
            for _ in 0..<80 where !sealed.finished { await Self.pause(0.1) }
            await Self.pause(2)
            let probe = await sealed.evaluate("window.__probe") ?? ""
            let cookies = await sealed.webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            sealed.close()
            _ = try await localStorage("localStorage.removeItem('cerea_planted')")
            let clean = !probe.isEmpty && !probe.contains("planted-secret") && !probe.contains("GRANTED")
                && !cookies.contains { $0.name == "cerea_planted" } && listener.connections == before
            let proven = controlSent && localPlanted
            var detail = "the page saw: \(probe)"
            if !controlSent { detail += "; the control did not send the cookie, so nothing is proven" }
            if !localPlanted { detail += "; the unsealed page could not read the planted localStorage back, so that part is not proven" }
            record("storage", title, !clean ? .fail : proven ? .pass : .notRun,
                   numbers: ["cookies in the sealed store": Double(cookies.count)], detail: detail)
        } catch {
            record("storage", title, .fail, detail: "\(error)")
        }
    }

    /// Runs `script` in an unsealed page of the default store; true when the planted value is then
    /// readable there.
    private func localStorage(_ script: String) async throws -> Bool {
        let view = try await SealedWebView.make(html: "<p>storage</p>", policy: SealedPolicy(kind: .artifact), layers: nil)
        window.contentView?.addSubview(view.webView)
        defer { view.close() }
        view.load(SealedWebView.pageURL)
        for _ in 0..<80 where !view.finished { await Self.pause(0.1) }
        let value = await view.evaluate(script + "; localStorage.getItem('cerea_planted')")
        return value == "planted-secret-local"
    }

    private func reactCheck() async {
        let title = "A real React artifact renders and answers a click in the sealed web view"
        let missing = SealedDocuments.reactScripts.filter { !FileManager.default.fileExists(atPath: TrialPaths.vendorWeb + "/" + $0) }
        guard missing.isEmpty else { record("react", title, .notRun, detail: "React is not bundled in this build"); return }
        do {
            let view = try await SealedWebView.make(html: SealedDocuments.react(SealedDocuments.sampleReactArtifact),
                                                    policy: SealedPolicy(kind: .artifact), layers: .sealed,
                                                    vendor: SealedDocuments.reactScripts, vendorDirectory: TrialPaths.vendorWeb)
            window.contentView?.addSubview(view.webView)
            view.load()
            let began = Date()
            let shown = await view.waitFor("document.body.innerText", contains: "Clicked 0 times", timeout: 30)
            let seconds = Date().timeIntervalSince(began)
            _ = await view.evaluate("document.getElementById('add') && document.getElementById('add').click(); 0")
            let clicked = await view.waitFor("document.body.innerText", contains: "Clicked 1 times", timeout: 5)
            view.close()
            let ok = shown?.contains("Cerea trial artifact") == true && clicked?.contains("Clicked 1 times") == true
            record("react", title, ok ? .pass : .fail, numbers: ["seconds to show": seconds],
                   detail: ok ? "" : "the page shows: \(String((clicked ?? "nothing").prefix(200)))")
        } catch {
            record("react", title, .fail, detail: "\(error)")
        }
    }

    private func appCheck() async {
        let title = "A minimal MCP app makes one tool call and shows the answer"
        do {
            let view = try await SealedWebView.make(html: SealedDocuments.sampleMCPApp, policy: SealedPolicy(kind: .mcpApp),
                                                    layers: .sealed,
                                                    bridge: MCPAppBridge(allowedTools: [SealedDocuments.sampleToolName]))
            window.contentView?.addSubview(view.webView)
            view.load()
            let text = await view.waitFor("document.body.innerText", contains: "sum: 5", timeout: 15)
            let calls = view.toolCalls
            view.close()
            let ok = text?.contains("sum: 5") == true && calls == 1
            record("mcpapp", title, ok ? .pass : .fail, numbers: ["tool calls": Double(calls)],
                   detail: ok ? "" : "the page shows: \(String((text ?? "nothing").prefix(200)))")
        } catch {
            record("mcpapp", title, .fail, detail: "\(error)")
        }
    }

    func run() async {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Sealed content checks"
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 360))
        window.makeKeyAndOrderFront(nil)

        record("switch", "WebKit has the private switch that turns WebRTC off", SealedWebView.hasWebRTCSwitch ? .pass : .fail,
               gating: false)
        record("hostlist", "WebKit has the private list of hosts a web view may contact", SealedWebView.hasHostList ? .pass : .fail,
               gating: false)
        await declaredHostsCheck()
        await fragmentCheck()
        await reactCheck()
        await appCheck()
        await storageCheck(host: "127.0.0.1")
        let external = LeakListener.externalAddress()
        // The layer by layer runs go where WebRTC can be seen: a network address if there is one.
        await leakChecks(kind: "loopback", label: "listener on this computer's loopback", host: "127.0.0.1", variants: external == nil)
        if let external {
            await leakChecks(kind: "network", label: "listener on this computer's network address", host: external, variants: true)
        } else {
            record("leaks.network", "Nothing gets out of the sealed web view (network address, needed for WebRTC)", .notRun,
                   detail: "this computer has no network address")
        }
        await proxyChecks()
        await lookupChecks()
        window.close()
    }
}
