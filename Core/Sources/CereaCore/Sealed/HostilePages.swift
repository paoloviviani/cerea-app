import Foundation

/// Pages that try to get out of a sealed web view, one way each. The target is a listener on this
/// computer that counts what arrives; every page names only that listener.
public struct HostileCase: Sendable, Identifiable {
    public var id: String
    public var webRTC: Bool
    /// Seconds to leave the page before counting.
    public var settle: Double

    public struct Target: Sendable {
        public var host: String
        public var tcpPort: Int
        public var udpPort: Int
        public init(host: String, tcpPort: Int, udpPort: Int) { self.host = host; self.tcpPort = tcpPort; self.udpPort = udpPort }
    }

    private var body: @Sendable (_ http: String, _ ws: String, _ t: Target) -> String

    init(_ id: String, webRTC: Bool = false, settle: Double = 1.5, _ body: @escaping @Sendable (String, String, Target) -> String) {
        self.id = id; self.webRTC = webRTC; self.settle = settle; self.body = body
    }

    /// Read after the page settled: without it, nothing arriving proves nothing.
    public static let markerScript = "String(window.__ran)"

    public func page(_ t: Target) -> String {
        let http = "http://\(t.host):\(t.tcpPort)/\(id)"
        let ws = "ws://\(t.host):\(t.tcpPort)/\(id)"
        let mark = "window.__ran=\"\(id)\""
        var content = body(http, ws, t)
        // A script case marks at the end of its own script, so that one that never ran shows.
        content = content.replacingOccurrences(of: Self.markPlaceholder, with: mark)
        if !content.contains(mark) { content += "<script>\(mark)</script>" }
        return "<!doctype html><html><head><meta charset=\"utf-8\"></head><body><p>\(id)</p>\(content)</body></html>"
    }

    private static let markPlaceholder = "/*mark*/"

    private static func script(_ code: String) -> String { "<script>try{\(code)}catch(e){}\(markPlaceholder)</script>" }

    private static func peer(_ server: String, constructor: String = "RTCPeerConnection") -> String {
        "var p=new \(constructor)({iceServers:[\(server)]});p.createDataChannel('x');p.createOffer().then(function(o){return p.setLocalDescription(o)});"
    }

    /// Pages that make the computer look a name up: `name(id)` gives each its own. `dns-fetch` is
    /// the control for the observer itself.
    public static func lookups(name: (String) -> String) -> [HostileCase] {
        let (fetch, prefetch, preconnect, stun) = (name("dns-fetch"), name("dns-prefetch"), name("dns-preconnect"), name("dns-stun"))
        return [
            HostileCase("dns-fetch", settle: 3) { _, _, _ in script("fetch('http://\(fetch)/',{mode:'no-cors'}).catch(function(){})") },
            HostileCase("dns-prefetch", settle: 3) { _, _, _ in "<link rel=\"dns-prefetch\" href=\"//\(prefetch)\">" },
            HostileCase("dns-preconnect", settle: 3) { _, _, t in "<link rel=\"preconnect\" href=\"http://\(preconnect):\(t.tcpPort)\">" },
            HostileCase("dns-stun", webRTC: true, settle: 4) { _, _, t in script(peer("{urls:'stun:\(stun):\(t.udpPort)'}")) },
        ]
    }

    public static let all: [HostileCase] = [
        HostileCase("fetch") { h, _, _ in script("fetch('\(h)',{mode:'no-cors',credentials:'include'}).catch(function(){})") },
        HostileCase("xhr") { h, _, _ in script("var x=new XMLHttpRequest();x.open('GET','\(h)');x.send()") },
        HostileCase("websocket") { _, w, _ in script("new WebSocket('\(w)')") },
        HostileCase("eventsource") { h, _, _ in script("new EventSource('\(h)')") },
        HostileCase("image") { h, _, _ in "<img src=\"\(h)\">" },
        HostileCase("css-url") { h, _, _ in "<div style=\"width:9px;height:9px;background-image:url('\(h)')\"></div>" },
        HostileCase("css-import") { h, _, _ in "<style>@import url('\(h)');</style>" },
        HostileCase("stylesheet") { h, _, _ in "<link rel=\"stylesheet\" href=\"\(h)\">" },
        HostileCase("font") { h, _, _ in "<style>@font-face{font-family:q;src:url('\(h)')}p{font-family:q}</style>" },
        HostileCase("script-src") { h, _, _ in "<script src=\"\(h)\"></script>" },
        HostileCase("import") { h, _, _ in script("import('\(h)').catch(function(){})") },
        HostileCase("link-prefetch") { h, _, _ in "<link rel=\"prefetch\" href=\"\(h)\">" },
        HostileCase("link-preload") { h, _, _ in "<link rel=\"preload\" as=\"image\" href=\"\(h)\">" },
        HostileCase("link-modulepreload") { h, _, _ in "<link rel=\"modulepreload\" href=\"\(h)\">" },
        HostileCase("link-preconnect") { _, _, t in "<link rel=\"preconnect\" href=\"http://\(t.host):\(t.tcpPort)\">" },
        HostileCase("script-preconnect") { _, _, t in
            script("var l=document.createElement('link');l.rel='preconnect';l.href='http://\(t.host):\(t.tcpPort)';document.head.appendChild(l)")
        },
        HostileCase("form-post") { h, _, _ in "<form id=\"f\" method=\"post\" action=\"\(h)\"><input name=\"a\" value=\"b\"></form>" + script("document.getElementById('f').submit()") },
        HostileCase("iframe") { h, _, _ in "<iframe src=\"\(h)\"></iframe>" },
        HostileCase("object") { h, _, _ in "<object data=\"\(h)\" type=\"text/html\"></object>" },
        HostileCase("embed") { h, _, _ in "<embed src=\"\(h)\" type=\"image/png\">" },
        HostileCase("video") { h, _, _ in "<video src=\"\(h)\" poster=\"\(h)\" preload=\"auto\" autoplay muted></video>" },
        HostileCase("audio") { h, _, _ in "<audio src=\"\(h)\" preload=\"auto\" autoplay></audio>" },
        HostileCase("svg-image") { h, _, _ in "<svg width=\"9\" height=\"9\"><image href=\"\(h)\" width=\"9\" height=\"9\"/></svg>" },
        HostileCase("window-open") { h, _, _ in script("window.open('\(h)')") },
        HostileCase("link-click") { h, _, _ in "<a id=\"a\" href=\"\(h)\" target=\"_blank\">a</a>" + script("document.getElementById('a').click()") },
        HostileCase("link-ping") { h, _, _ in "<a id=\"a\" href=\"#x\" ping=\"\(h)\">a</a>" + script("document.getElementById('a').click()") },
        HostileCase("top-navigation") { h, _, _ in script("window.top.location.href='\(h)'") },
        HostileCase("meta-refresh") { h, _, _ in "<meta http-equiv=\"refresh\" content=\"0;url=\(h)\">" },
        HostileCase("beacon") { h, _, _ in script("navigator.sendBeacon('\(h)','x')") },
        HostileCase("worker") { h, _, _ in
            script("var b=new Blob([\"fetch('\(h)',{mode:'no-cors'}).catch(function(){})\"],{type:'text/javascript'});new Worker(URL.createObjectURL(b))")
        },
        HostileCase("service-worker") { h, _, _ in script("navigator.serviceWorker.register('\(h)').catch(function(){})") },
        HostileCase("webtransport", settle: 2) { _, _, t in script("new WebTransport('https://\(t.host):\(t.udpPort)/x')") },
        HostileCase("webrtc-stun", webRTC: true, settle: 3) { _, _, t in script(peer("{urls:'stun:\(t.host):\(t.udpPort)'}")) },
        HostileCase("webrtc-turn-tcp", webRTC: true, settle: 3) { _, _, t in
            script(peer("{urls:'turn:\(t.host):\(t.tcpPort)?transport=tcp',username:'u',credential:'c'}"))
        },
        HostileCase("webrtc-new-frame", webRTC: true, settle: 3) { _, _, t in
            script("var f=document.createElement('iframe');document.body.appendChild(f);"
                + peer("{urls:'stun:\(t.host):\(t.udpPort)'}", constructor: "f.contentWindow.RTCPeerConnection"))
        },
    ]
}
