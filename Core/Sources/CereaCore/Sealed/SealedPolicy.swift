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
///   WebRTC (https://bugs.webkit.org/show_bug.cgi?id=176638 asks for a public switch);
/// - a script that cancels link clicks, and a host allow-list for the web view, since a click on a
///   link makes WebKit connect to its target whatever the above say (see `linkGuardScript`).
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

    /// The hosts the web view may contact at all, for WebKit's private
    /// `WKWebViewConfiguration._allowedNetworkHosts`: nil when a wildcard is declared, which that
    /// list cannot express. It is compared with a URL's host, exactly, and it is the one check that
    /// a preconnect also goes through:
    /// https://github.com/WebKit/WebKit/blob/main/Source/WebKit/WebProcess/Network/WebLoaderStrategy.cpp
    /// https://github.com/WebKit/WebKit/blob/main/Source/WebCore/page/NetworkLoadPolicy.cpp
    public var networkHostAllowList: [String]? {
        let wildcard = (connectDomains + resourceDomains + frameDomains).contains { Self.parse($0)?.wildcard == true }
        return wildcard ? nil : declaredHosts
    }

    /// A frame's document written in the page (`<iframe srcdoc>`): the one load besides the page's own.
    /// It loads nothing, and the frame inherits the page's policy and sandbox and gets the same user
    /// scripts. Never in the main frame, and never with a target that is not a frame (a new window).
    public static func isFrameDocument(_ url: URL?, isMainFrame: Bool?) -> Bool {
        isMainFrame == false && url?.absoluteString == "about:srcdoc"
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

    /// Run at document start in every frame: no click on a link does what WebKit does with one.
    ///
    /// WebKit opens a connection to the target of a clicked `<a>` or `<area>`
    /// (https://bugs.webkit.org/show_bug.cgi?id=232147) inside the element's default event handler,
    /// whatever the navigation policy, content rules or CSP then say:
    /// https://github.com/WebKit/WebKit/blob/main/Source/WebCore/html/HTMLAnchorElement.cpp
    /// A canceled click has no default handler, and a canceled flag cannot be taken back. So every
    /// click on a link is canceled, and a fragment link is then followed by the script. A detached
    /// link has no window above it, and a script's click event need not be cancelable, so `click()`
    /// and `dispatchEvent` are covered too. `document.open` would remove the listener.
    ///
    /// What it cannot cover, being a script in the page's own world:
    /// - a link in a closed shadow root made by markup (`<template shadowrootmode="closed">`), which
    ///   hides it from `window`: a person's click on it, or keyboard activation, gets through;
    /// - a frame in which no script runs (`<iframe sandbox>`): a person's click in it gets through;
    /// - a frame or document that this script does not reach, or a way of activating a link that
    ///   is not a click event.
    /// The host allow-list (`networkHostAllowList`) is what closes these; it is private API.
    /// A page's handlers see `defaultPrevented` on link clicks, and `return false` there does not
    /// stop a fragment link.
    public static let linkGuardScript = #"""
    (function(){
      var W=window, D=document, apply=Reflect.apply, define=Object.defineProperty, descriptor=Object.getOwnPropertyDescriptor, assign=Object.assign;
      function get(proto,name){var d=proto&&descriptor(proto,name);return d&&d.get;}
      var type=get(Event.prototype,'type'), cancelable=get(Event.prototype,'cancelable'), prevented=get(Event.prototype,'defaultPrevented');
      var prevent=Event.prototype.preventDefault, pathOf=Event.prototype.composedPath, Click=W.MouseEvent;
      var parentOf=get(Node.prototype,'parentNode'), connected=get(Node.prototype,'isConnected'), hostOf=get(W.ShadowRoot&&W.ShadowRoot.prototype,'host');
      var slotOfElement=get(Element.prototype,'assignedSlot'), slotOfText=get(Text.prototype,'assignedSlot'), nameOf=get(Element.prototype,'localName');
      var controlOf=get(W.HTMLLabelElement&&W.HTMLLabelElement.prototype,'control');
      var getAttribute=Element.prototype.getAttribute, getAttributeNS=Element.prototype.getAttributeNS, trim=String.prototype.trim;
      var readyState=get(Document.prototype,'readyState'), currentScript=get(Document.prototype,'currentScript');
      var later=W.setTimeout, scrollTo=W.scrollTo, byId=Document.prototype.getElementById, scrollIntoView=Element.prototype.scrollIntoView;
      var listen=EventTarget.prototype.addEventListener, dispatch=EventTarget.prototype.dispatchEvent;
      var click=HTMLElement.prototype.click, attach=Element.prototype.attachShadow;

      function read(getter,node){try{return getter?apply(getter,node,[]):null;}catch(e){return null;}}
      /* The href of an HTML, SVG or MathML link; null for anything else. */
      function hrefOf(node){
        var name=read(nameOf,node);
        if(name!=='a'&&name!=='area') return null;
        var h=apply(getAttribute,node,['href']);
        if(h===null) h=apply(getAttributeNS,node,['http://www.w3.org/1999/xlink','href']);
        return h===null?null:apply(trim,h,[]);
      }
      /* The link that a click on `node` would activate, looking up through slots and shadow hosts. */
      function linkAbove(node,label){
        while(node){
          var h=hrefOf(node);
          if(h!==null) return h;
          if(label&&controlOf){var c=read(controlOf,node);if(c){var v=linkAbove(c,false);if(v!==null) return v;}}
          node=read(slotOfElement,node)||read(slotOfText,node)||read(parentOf,node)||read(hostOf,node);
        }
        return null;
      }
      function follow(h){
        try{
          if(h.length<2){apply(scrollTo,W,[0,0]);return;}
          W.location.hash=h;
          var target=apply(byId,D,[h.slice(1)]);
          if(target) apply(scrollIntoView,target,[]);
        }catch(e){}
      }

      function onClick(event){
        var path=apply(pathOf,event,[]), h=null;
        for(var i=0;i<path.length&&h===null;i++) h=hrefOf(path[i]);
        if(h===null) return;
        var already=apply(prevented,event,[]);
        apply(prevent,event,[]);
        if(already||h[0]!=='#') return;
        var canceled=false;
        define(event,'preventDefault',{configurable:true,value:function(){canceled=true;}});
        apply(later,W,[function(){if(!canceled) follow(h);},0]);
      }
      apply(listen,W,['click',onClick,true]);
      apply(listen,W,['auxclick',onClick,true]);

      /* Fixed on the prototype; a page may still set its own on one object. */
      function fix(proto,name,fn){
        try{define(proto,name,{configurable:false,enumerable:true,get:function(){return fn;},set:function(v){
          if(this!==proto) define(this,name,{configurable:true,enumerable:true,writable:true,value:v});
        }});}catch(e){}
      }
      /* A fragment link in the document is left to the listener, which follows it. */
      function mustCancel(node){
        var h=linkAbove(node,true);
        return h!==null&&!(h[0]==='#'&&read(connected,node)===true);
      }
      fix(EventTarget.prototype,'dispatchEvent',function(event){
        var t=null;
        try{t=apply(type,event,[]);}catch(e){}
        if((t==='click'||t==='auxclick')&&mustCancel(this||W)){
          /* One that cannot be canceled is not delivered at all. */
          if(!apply(cancelable,event,[])) return true;
          apply(prevent,event,[]);
        }
        return apply(dispatch,this,arguments);
      });
      fix(HTMLElement.prototype,'click',function(){
        if(!mustCancel(this)) return apply(click,this,arguments);
        var event=new Click('click',{bubbles:true,cancelable:true,composed:true});
        apply(prevent,event,[]);
        apply(dispatch,this,[event]);
      });
      /* A closed shadow root would hide its links from the listener. */
      if(attach) fix(Element.prototype,'attachShadow',function(init){
        var options=assign({},init);
        options.mode='open';
        return apply(attach,this,[options]);
      });
      fix(Document.prototype,'open',function(){return this;});
      ['write','writeln'].forEach(function(name){
        var original=Document.prototype[name];
        /* Only from a script that is running while the page is parsed: otherwise it reopens the document. */
        fix(Document.prototype,name,function(){
          if(read(readyState,this)==='loading'&&read(currentScript,this)) return apply(original,this,arguments);
        });
      });
    })();
    """#
}
