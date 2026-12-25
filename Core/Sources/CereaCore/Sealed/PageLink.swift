import Foundation

/// A link that a page or a document of the assistant's holds: what may be offered to the user, and how
/// its address is shown. Nothing here opens anything. The rules are those of Cerea's
/// src/lib/utils/externalLink.ts and pdfLink.ts.
public enum PageLink {
    /// An absolute http(s) address without a user name (`https://known.example@other.example` reads as
    /// the first and goes to the second); from a document also a mail address. Anything else is nil.
    public static func address(_ url: URL, mail: Bool = false) -> URL? {
        let text = url.absoluteString
        guard !text.isEmpty, !text.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https":
            guard url.user == nil, url.password == nil, url.host?.isEmpty == false else { return nil }
            return url
        case "mailto": return mail ? url : nil
        default: return nil
        }
    }

    public static func address(_ href: String, mail: Bool = false) -> URL? {
        URL(string: href).flatMap { address($0, mail: mail) }
    }

    /// The whole address as it will be opened, and where in it the host stands (none for mail). Every
    /// character outside ASCII is shown escaped, so that no letter can pass for another.
    public static func shown(_ url: URL) -> (text: String, host: Range<String.Index>?) {
        var text = ""
        for scalar in url.absoluteString.unicodeScalars {
            if scalar.isASCII {
                text.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 { text += String(format: "%%%02X", byte) }
            }
        }
        guard url.scheme?.lowercased() != "mailto", let mark = text.range(of: "://") else { return (text, nil) }
        let end = text[mark.upperBound...].firstIndex { "/?#".contains($0) } ?? text.endIndex
        return (text, mark.upperBound..<end)
    }

    /// The name of the handler `watchScript` posts to, known only in its own content world.
    public static let messageName = "pageLink"

    /// Run in a content world of the app's own, which the page's scripts cannot reach: it tells the app
    /// which web link a click of the user was on. It reads the event only: the click is canceled, and
    /// stays canceled, by `SealedPolicy.linkGuardScript`. A click made by script is not trusted and is
    /// not reported.
    public static let watchScript = #"""
    (function(){
      function ask(event){
        if(!event.isTrusted||event.button===2) return;
        var path=event.composedPath(), link=null;
        for(var i=0;i<path.length&&!link;i++){
          if(path[i].nodeType===1&&path[i].localName==='a') link=path[i];
        }
        if(!link) return;
        var raw=link.getAttribute('href')||link.getAttributeNS('http://www.w3.org/1999/xlink','href')||'';
        if(!/^\s*https?:/i.test(raw)) return;
        var href=link.href;
        if(typeof href!=='string'){try{href=new URL(raw.trim()).href;}catch(e){return;}}
        window.webkit.messageHandlers.pageLink.postMessage(href);
      }
      window.addEventListener('click',ask,true);
      window.addEventListener('auxclick',ask,true);
    })();
    """#
}
