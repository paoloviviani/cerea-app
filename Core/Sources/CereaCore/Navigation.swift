import Foundation

public enum NavigationVerdict: Equatable, Sendable { case allow, openOutside, cancel }

extension Server {
    /// Where the web view may go. Signing in may pass through hosts nobody can list ahead (a portal
    /// that redirects again, a provider that federates to another domain), so then any https page may
    /// load. That widens navigation only: certificate exceptions stay with `allowsHost`. Outside
    /// sign-in, only the server and the sign-in host load; links elsewhere open in the browser.
    /// `userOpened` is a clicked link or a new window.
    public func navigation(to url: URL, signingIn: Bool, userOpened: Bool) -> NavigationVerdict {
        let scheme = url.scheme?.lowercased() ?? ""
        if ["about", "blob", "data"].contains(scheme) { return .allow }
        if let host = url.host, Discovery.isSecure(url) {
            if allowsHost(host) || (signingIn && scheme == "https") { return .allow }
        }
        return userOpened && ["http", "https", "mailto", "tel"].contains(scheme) ? .openOutside : .cancel
    }
}
