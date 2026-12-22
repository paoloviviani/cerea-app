import AppKit
import CereaCore
import WebKit

/// Part 4, unattended: hostile pages against a listener on this computer, then the two samples.
@MainActor
final class SealedChecks {
    private let writer: ReportWriter
    private var window: NSWindow!

    init(writer: ReportWriter) { self.writer = writer }

    private struct Hits: Sendable {
        var tcp: Int
        var udp: Int
        var any: Bool { tcp > 0 || udp > 0 }
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func runCase(_ hostile: HostileCase, host: String, layers: SealedLayers?) async -> Hits? {
        do {
            let listener = try LeakListener(host: host)
            defer { listener.stop() }
            let page = hostile.page(.init(host: host, tcpPort: listener.tcpPort, udpPort: listener.udpPort))
            let view = try await SealedWebView.make(html: page, policy: SealedPolicy(kind: .artifact), layers: layers)
            window.contentView?.addSubview(view.webView)
            view.load()
            for _ in 0..<80 where !view.finished { await Self.pause(0.1) }
            await Self.pause(hostile.settle)
            let hits = Hits(tcp: listener.connections, udp: listener.datagrams)
            view.close()
            return hits
        } catch {
            print("case \(hostile.id): \(error)")
            return nil
        }
    }

    /// Several at a time, each with its own listener, so nothing is counted against another.
    private func runCases(_ cases: [HostileCase], host: String, layers: SealedLayers?) async -> [String: Hits] {
        var results: [String: Hits] = [:]
        for start in stride(from: 0, to: cases.count, by: 6) {
            let batch = Array(cases[start..<min(start + 6, cases.count)])
            let tasks = batch.map { hostile in
                Task { @MainActor in (hostile.id, await self.runCase(hostile, host: host, layers: layers)) }
            }
            for task in tasks {
                let (id, hits) = await task.value
                results[id] = hits
            }
        }
        return results
    }

    private func list(_ ids: [String]) -> String { ids.isEmpty ? "none" : ids.sorted().joined(separator: ", ") }

    private func record(_ id: String, _ title: String, _ status: TrialReport.Status, gating: Bool = true,
                        numbers: [String: Double] = [:], detail: String = "") {
        writer.record(.init("sealed.\(id)", .sealed, title, status, gating: gating, numbers: numbers, detail: detail))
    }

    private func leakChecks(kind: String, label: String, host: String, variants: Bool) async {
        let cases = HostileCase.all
        let control = await runCases(cases, host: host, layers: nil)
        let proven = cases.map(\.id).filter { control[$0]?.any == true }
        let unproven = cases.map(\.id).filter { control[$0]?.any != true }
        // Without these the listener is not shown to detect anything.
        var essential = ["fetch", "image", "websocket"]
        if kind == "network" { essential.append("webrtc-stun") }
        let detects = essential.allSatisfy { proven.contains($0) }
        record("control.\(kind)", "The unsealed web view reaches the listener (\(label))", detects ? .pass : .fail,
               numbers: ["cases that reached": Double(proven.count), "cases": Double(cases.count)],
               detail: "did not reach even unsealed, so not proven: \(list(unproven))")

        let sealed = await runCases(cases, host: host, layers: .sealed)
        let leaked = cases.map(\.id).filter { sealed[$0]?.any == true }
        let lost = cases.map(\.id).filter { sealed[$0] == nil }
        let status: TrialReport.Status = !leaked.isEmpty || !lost.isEmpty ? .fail : detects ? .pass : .notRun
        record("leaks.\(kind)", "Nothing gets out of the sealed web view (\(label))", status,
               numbers: [
                   "leaking cases": Double(leaked.count),
                   "connections": Double(sealed.values.reduce(0) { $0 + $1.tcp }),
                   "datagrams": Double(sealed.values.reduce(0) { $0 + $1.udp }),
                   "cases proven": Double(proven.count),
               ],
               detail: "leaked: \(list(leaked))\(lost.isEmpty ? "" : "; could not run: \(list(lost))")")

        guard variants else { return }
        let single: [(String, SealedLayers)] = [("CSP only", .csp), ("content rules only", .rules), ("proxy only", .proxy)]
        for (name, layers) in single {
            let result = await runCases(cases, host: host, layers: layers)
            let out = proven.filter { result[$0]?.any == true }
            record("layer.\(kind).\(name.replacingOccurrences(of: " ", with: "-"))", "What gets out with \(name) (\(label))",
                   out.isEmpty ? .pass : .fail, gating: false, numbers: ["leaking cases": Double(out.count)], detail: list(out))
        }
        let webrtc = cases.filter(\.webRTC)
        let webRTCOnly: [(String, SealedLayers)] = [
            ("the guard script only", .guardScript), ("the private switch only", .webRTCOff),
            ("Lockdown Mode only", .lockdown), ("all but the private switch", [.csp, .rules, .proxy, .guardScript]),
        ]
        for (name, layers) in webRTCOnly {
            let result = await runCases(webrtc, host: host, layers: layers)
            let out = webrtc.map(\.id).filter { proven.contains($0) && result[$0]?.any == true }
            record("webrtc.\(kind).\(name.replacingOccurrences(of: " ", with: "-"))", "WebRTC with \(name) (\(label))",
                   out.isEmpty ? .pass : .fail, gating: false, numbers: ["leaking cases": Double(out.count)], detail: list(out))
        }
    }

    private func storageCheck(host: String) async {
        let title = "Cookies and storage of the app's default store are out of reach"
        do {
            let listener = try LeakListener(host: host)
            defer { listener.stop() }
            let store = WKWebsiteDataStore.default().httpCookieStore
            guard let cookie = HTTPCookie(properties: [
                .domain: host, .path: "/", .name: "cerea_planted", .value: "planted-secret",
                .expires: Date().addingTimeInterval(3600),
            ]) else { record("storage", title, .notRun, detail: "no cookie could be made"); return }
            await store.setCookie(cookie)
            defer { store.delete(cookie, completionHandler: nil) }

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
            let clean = !probe.isEmpty && !probe.contains("planted-secret") && !probe.contains("GRANTED")
                && !cookies.contains { $0.name == "cerea_planted" } && listener.connections == before
            record("storage", title, !controlSent ? .notRun : clean ? .pass : .fail,
                   numbers: ["cookies in the sealed store": Double(cookies.count)],
                   detail: controlSent ? "the page saw: \(probe)" : "the control did not send the cookie, so nothing is proven")
        } catch {
            record("storage", title, .fail, detail: "\(error)")
        }
    }

    private func reactCheck() async {
        let title = "A real React artifact renders and answers a click in the sealed web view"
        let missing = SealedDocuments.reactScripts.filter { !FileManager.default.fileExists(atPath: TrialPaths.vendorWeb + "/" + $0) }
        guard missing.isEmpty else { record("react", title, .notRun, detail: "React is not bundled in this build"); return }
        do {
            let view = try await SealedWebView.make(html: SealedDocuments.react(SealedDocuments.sampleReactArtifact),
                                                    policy: SealedPolicy(kind: .artifact), layers: .sealed,
                                                    vendor: SealedDocuments.reactScripts)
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
        window.close()
    }
}
