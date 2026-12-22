import Foundation

/// What a page made by a model, or an MCP app's page, may load in a web view: nothing, apart from
/// its own scheme and the hosts it declares. These are the texts only; the web view that enforces
/// them is the app's. Policies follow Cerea's src/lib/utils/previewSrcdoc.ts and mcpApp.ts.
///
/// Several layers, because none covers everything in WebKit:
/// - the CSP, sent as a real response header by a WKURLSchemeHandler (so `sandbox` works, which a
///   `<meta>` policy ignores: https://www.w3.org/TR/CSP3/#meta-element);
/// - a WKContentRuleList that blocks every load but the page's own scheme and declared hosts
///   (https://developer.apple.com/documentation/webkit/wkcontentrulelist);
/// - a script that removes the peer-connection constructors, since neither of the above applies to
///   WebRTC (https://bugs.webkit.org/show_bug.cgi?id=176638 asks for a public switch).
public struct SealedPolicy: Equatable, Sendable {
    public static let scheme = "cerea-sealed"

    public enum Kind: Sendable { case artifact, mcpApp }

    public var kind: Kind
    public private(set) var connectDomains: [String]
    public private(set) var resourceDomains: [String]
    public private(set) var frameDomains: [String]
    /// Declared sources that were refused, for the log.
    public private(set) var dropped: [String]

    private static let maxDomains = 32

    /// `ownOrigins`: where Cerea itself is served. A page may never be given it.
    public init(kind: Kind, connect: [String] = [], resources: [String] = [], frames: [String] = [], ownOrigins: [String] = []) {
        self.kind = kind
        var dropped: [String] = []
        func clean(_ list: [String]) -> [String] {
            var kept: [String] = []
            for raw in list {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard Self.isDomainSource(value), !Self.covers(value, ownOrigins) else { dropped.append(String(value.prefix(80))); continue }
                if !kept.contains(value), kept.count < Self.maxDomains { kept.append(value) }
            }
            return kept
        }
        connectDomains = clean(connect)
        resourceDomains = clean(resources)
        frameDomains = clean(frames)
        self.dropped = dropped
    }

    private struct Source { var scheme: String; var wildcard: Bool; var host: String; var port: Int? }

    /// https or wss, an optional `*.` first label (then at least two more labels), an optional port.
    /// Nothing else: no path, no keyword, no quote or separator.
    private static func parse(_ value: String) -> Source? {
        guard value.utf8.count <= 253, let mark = value.range(of: "://") else { return nil }
        let scheme = String(value[..<mark.lowerBound])
        guard scheme == "https" || scheme == "wss" else { return nil }
        var rest = String(value[mark.upperBound...])
        var port: Int?
        if let colon = rest.firstIndex(of: ":") {
            let digits = rest[rest.index(after: colon)...]
            guard !digits.isEmpty, digits.count <= 5, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let p = Int(digits), p > 0, p <= 65535 else { return nil }
            port = p
            rest = String(rest[..<colon])
        }
        let wildcard = rest.hasPrefix("*.")
        if wildcard { rest.removeFirst(2) }
        let labels = rest.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ label in
            !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }) else { return nil }
        return Source(scheme: scheme, wildcard: wildcard, host: rest, port: port)
    }

    public static func isDomainSource(_ value: String) -> Bool { parse(value) != nil }

    private static func covers(_ value: String, _ ownOrigins: [String]) -> Bool {
        guard let source = parse(value) else { return false }
        return ownOrigins.contains { origin in
            guard let own = URLComponents(string: origin), let host = own.host?.lowercased() else { return false }
            let ownPort = own.port ?? (own.scheme == "http" ? 80 : 443)
            if source.wildcard { return host == source.host || host.hasSuffix("." + source.host) }
            return host == source.host && (source.port ?? 443) == ownPort
        }
    }

    /// The hosts a proxy must let through (`ProxyConfiguration.excludedDomains`).
    public var declaredHosts: [String] {
        var hosts: [String] = []
        for value in connectDomains + resourceDomains + frameDomains {
            if let s = Self.parse(value), !hosts.contains(s.host) { hosts.append(s.host) }
        }
        return hosts
    }

    public var contentSecurityPolicy: String {
        let own = Self.scheme + ":"
        let resource = resourceDomains.isEmpty ? "" : " " + resourceDomains.joined(separator: " ")
        let connect = connectDomains.isEmpty ? "'none'" : connectDomains.joined(separator: " ")
        let frame = frameDomains.isEmpty ? "'none'" : frameDomains.joined(separator: " ")
        // Artifacts are compiled in the page (Babel), so they need eval; MCP apps are not given it.
        let eval = kind == .artifact ? " 'unsafe-eval' 'wasm-unsafe-eval'" : ""
        return [
            "default-src 'none'",
            "script-src 'unsafe-inline'\(eval) \(own)\(resource)",
            "style-src 'unsafe-inline' \(own)\(resource)",
            "img-src data: blob: \(own)\(resource)",
            "media-src data: blob:\(resource)",
            "font-src data:\(resource)",
            "worker-src blob:",
            "connect-src \(connect)",
            "frame-src \(frame)",
            "object-src 'none'",
            "base-uri 'none'",
            "form-action 'none'",
            // An opaque origin: no cookies or storage, no popups, no top navigation, no dialogs.
            "sandbox allow-scripts",
        ].joined(separator: "; ")
    }

    public func responseHeaders(mimeType: String, length: Int) -> [String: String] {
        [
            "Content-Type": mimeType.hasPrefix("text/") || mimeType.hasSuffix("javascript") ? mimeType + "; charset=utf-8" : mimeType,
            "Content-Length": String(length),
            "Content-Security-Policy": contentSecurityPolicy,
            "X-Content-Type-Options": "nosniff",
            "X-DNS-Prefetch-Control": "off",
            "Referrer-Policy": "no-referrer",
            "Cache-Control": "no-store",
        ]
    }

    private static func escapeFilter(_ host: String) -> String { host.replacingOccurrences(of: ".", with: "\\.") }

    /// The content rule list, as WebKit's JSON. Block everything, then un-block what is allowed.
    /// WebKit's `url-filter` has no `|` or `{n}`.
    /// https://developer.apple.com/documentation/safariservices/creating-a-content-blocker
    public var contentRuleList: String {
        var allowed = ["^\(Self.scheme):", "^data:", "^blob:"]
        for value in connectDomains + resourceDomains + frameDomains {
            guard let s = Self.parse(value) else { continue }
            let host = (s.wildcard ? "[^/:@]+\\." : "") + Self.escapeFilter(s.host)
            // `/` must follow the port, so `https://allowed.host:x@elsewhere` does not match.
            let port = s.port.map { $0 == 443 ? "" : ":\($0)" } ?? "(:[0-9]+)?"
            let filter = "^\(s.scheme)://\(host)\(port)/"
            if !allowed.contains(filter) { allowed.append(filter) }
        }
        var rules: [[String: Any]] = [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
        rules += allowed.map { ["trigger": ["url-filter": $0], "action": ["type": "ignore-previous-rules"]] }
        let data = (try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Run at document start in every frame. A second line of defence only: a frame made by script
    /// can offer fresh constructors before user scripts reach it.
    public static let guardScript = """
    (function(){
      var names=['RTCPeerConnection','webkitRTCPeerConnection','RTCDataChannel','RTCIceTransport','RTCDtlsTransport','RTCSctpTransport','WebTransport'];
      for (var i=0;i<names.length;i++){
        try{Object.defineProperty(window,names[i],{value:undefined,configurable:false,writable:false});}catch(e){}
      }
      try{window.open=function(){return null;};}catch(e){}
    })();
    """
}
