import Foundation

/// An address found in content the assistant or a file made, which may be opened after the user has
/// seen it whole (the web interface's rules): a web address without a name or password in it, or,
/// in a PDF, a mail address.
public struct ExternalLink: Equatable, Identifiable, Sendable {
    public let url: URL
    public let isMail: Bool
    /// The address shown, in three parts: the middle one is the computer it goes to, to be told
    /// apart from the rest. Together they are exactly what opens.
    public let start: String
    public let host: String
    public let rest: String

    public var id: String { url.absoluteString }
    public var address: String { start + host + rest }

    public init?(_ href: String, allowsMail: Bool = false) {
        guard let url = URL(string: href), let scheme = url.scheme?.lowercased() else { return nil }
        self.init(url, scheme: scheme, allowsMail: allowsMail)
    }

    public init?(url: URL, allowsMail: Bool = false) {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        self.init(url, scheme: scheme, allowsMail: allowsMail)
    }

    private init?(_ url: URL, scheme: String, allowsMail: Bool) {
        let all = url.absoluteString
        if scheme == "mailto", allowsMail {
            (self.url, isMail, start, host, rest) = (url, true, all, "", "")
            return
        }
        guard scheme == "http" || scheme == "https", let slashes = all.range(of: "://") else { return nil }
        let after = all[slashes.upperBound...]
        let authority = after.prefix { $0 != "/" && $0 != "?" && $0 != "#" && $0 != "\\" }
        // "https://known.example@elsewhere.example" goes elsewhere.
        guard !authority.isEmpty, !authority.contains("@"), url.user == nil, url.password == nil else { return nil }
        self.url = url
        isMail = false
        start = String(all[..<slashes.upperBound])
        host = String(authority)
        rest = String(after.dropFirst(authority.count))
    }
}
