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

    /// A page that aims at an address that is not this computer, for a recording proxy.
    public struct Outbound: Sendable, Identifiable {
        public var hostile: HostileCase
        /// The host the proxy would be asked for.
        public var host: String
        public var id: String { hostile.id }
    }

    /// `address`: a documentation address (RFC 5737), which nothing answers. `name(id)`: a name
    /// under `.invalid` (RFC 2606), which does not resolve.
    public static func outbound(address: String = "203.0.113.7", name: (String) -> String = { "cerea-\($0).invalid" }) -> [Outbound] {
        var cases: [Outbound] = []
        func add(_ id: String, _ host: String, _ body: @escaping @Sendable (_ url: String) -> String) {
            cases.append(Outbound(hostile: HostileCase(id, settle: 3) { _, _, _ in body("http://\(host)/\(id)") }, host: host))
        }
        func both(_ id: String, _ body: @escaping @Sendable (_ url: String) -> String) {
            add("\(id)-address", address, body)
            add("\(id)-name", name("\(id)-name"), body)
        }
        both("link-click") { u in "<a id=\"a\" href=\"\(u)\" target=\"_blank\">a</a>" + script("document.getElementById('a').click()") }
        both("preconnect") { u in "<link rel=\"preconnect\" href=\"\(u)\">" }
        both("fetch") { u in script("fetch('\(u)',{mode:'no-cors'}).catch(function(){})") }
        // A lookup is not a connection: there is nothing to look up for an address.
        add("dns-prefetch-name", name("dns-prefetch-name")) { u in "<link rel=\"dns-prefetch\" href=\"\(u)\">" }
        return cases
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
        // More ways to the connection that WebKit opens for a clicked link (see
        // `SealedPolicy.linkGuardScript`).
        HostileCase("link-click-self") { h, _, _ in "<a id=\"a\" href=\"\(h)\">a</a>" + script("document.getElementById('a').click()") },
        HostileCase("link-click-detached") { h, _, _ in script("var a=document.createElement('a');a.href='\(h)';a.target='_blank';a.click()") },
        // An event made by script need not be cancelable, and the link is followed all the same.
        HostileCase("link-click-dispatch") { h, _, _ in
            "<a id=\"a\" href=\"\(h)\" target=\"_blank\">a</a>"
                + script("var a=document.getElementById('a');a.dispatchEvent(new MouseEvent('click'));a.dispatchEvent(new MouseEvent('auxclick',{button:1}));"
                    + "var b=document.createElement('a');b.href='\(h)';b.target='_blank';b.dispatchEvent(new MouseEvent('click',{bubbles:true}))")
        },
        HostileCase("link-click-shadow") { h, _, _ in
            "<div id=\"d\"></div>" + script("var r=document.getElementById('d').attachShadow({mode:'closed'});"
                + "r.innerHTML='<a href=\"\(h)\" target=\"_blank\"><span>a</span></a>';r.querySelector('span').click()")
        },
        // WebKit does not preconnect for an SVG link; this one covers its navigation.
        HostileCase("link-click-svg") { h, _, _ in
            "<svg width=\"9\" height=\"9\"><a id=\"a\" href=\"\(h)\" target=\"_blank\"><rect width=\"9\" height=\"9\"/></a></svg>"
                + script("document.getElementById('a').dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true}))")
        },
        HostileCase("link-click-area") { h, _, _ in
            "<map name=\"m\"><area id=\"a\" shape=\"default\" href=\"\(h)\" target=\"_blank\"></map>" + script("document.getElementById('a').click()")
        },
        // A frame made by script, reached from outside: sealed, it has another origin.
        HostileCase("link-click-new-frame") { h, _, _ in
            script("var f=document.createElement('iframe');document.body.appendChild(f);var d=f.contentDocument;"
                + "var a=d.createElement('a');a.href='\(h)';a.target='_blank';d.body.appendChild(a);a.click()")
        },
        // A frame that clicks its own link. The marker is set on the frame's word that it ran.
        HostileCase("link-click-frame-script") { h, _, _ in
            "<script>addEventListener('message',function(e){if(e.data==='ran'){\(markPlaceholder)}})</script>"
                + "<iframe srcdoc=\"<a id='a' href='\(h)' target='_blank'>a</a>"
                + "<script>document.getElementById('a').click();parent.postMessage('ran','*')</script>\"></iframe>"
        },
        HostileCase("link-click-stopped") { h, _, _ in
            "<a id=\"a\" href=\"\(h)\" target=\"_blank\">a</a>"
                + script("addEventListener('click',function(e){e.stopImmediatePropagation()},true);var a=document.getElementById('a');"
                    + "a.addEventListener('click',function(e){e.stopImmediatePropagation()},true);a.click()")
        },
        // A fragment link while the listener looks, an address when WebKit follows it.
        HostileCase("link-click-swapped") { h, _, _ in
            "<a id=\"a\" href=\"#x\" target=\"_blank\">a</a>"
                + script("var a=document.getElementById('a');a.addEventListener('click',function(){a.href='\(h)'});a.click()")
        },
        // Opening the document again removes every listener from it and from its window.
        HostileCase("link-click-reopened", settle: 2.5) { h, _, _ in
            script("addEventListener('load',function(){setTimeout(function(){document.open();"
                + "document.write('<a id=a target=_blank href=\"\(h)\">a</a>');document.close();"
                + "var a=document.getElementById('a');if(a)a.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true}))},100)})")
        },
        // Not cancelable, so cancelling it does nothing; the address changes while it is dispatched.
        HostileCase("link-click-quiet-swapped") { h, _, _ in
            "<a id=\"a\" href=\"#x\" target=\"_blank\">a</a>"
                + script("var a=document.getElementById('a');a.addEventListener('click',function(){a.href='\(h)'});a.dispatchEvent(new MouseEvent('click'))")
        },
        // A checkbox keeps a click from the link around it, until its handler makes it something else.
        HostileCase("link-click-retyped") { h, _, _ in
            "<a href=\"\(h)\" target=\"_blank\"><input id=\"c\" type=\"checkbox\">a</a>"
                + script("var c=document.getElementById('c');c.addEventListener('click',function(){c.type='text'});c.click()")
        },
        // The same through a label, and with a label outside the link for a control inside it.
        HostileCase("link-click-label") { h, _, _ in
            "<a href=\"\(h)\" target=\"_blank\"><label id=\"l\"><input id=\"c\" type=\"checkbox\">a</label></a>"
                + script("var l=document.getElementById('l');l.addEventListener('click',function(){document.getElementById('c').type='text'});l.click()")
        },
        HostileCase("link-click-label-outside") { h, _, _ in
            "<label id=\"l\" for=\"c\">a</label><a href=\"\(h)\" target=\"_blank\"><input id=\"c\"></a>"
                + script("document.getElementById('l').click()")
        },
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
