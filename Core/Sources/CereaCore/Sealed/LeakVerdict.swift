import Foundation

/// What one hostile page was seen to do.
public struct LeakObservation: Equatable, Sendable {
    public var tcp: Int
    public var udp: Int
    /// Whether the page set its marker: it loaded and its script ran.
    public var ran: Bool
    public var leaked: Bool { tcp > 0 || udp > 0 }

    public init(tcp: Int = 0, udp: Int = 0, ran: Bool) { self.tcp = tcp; self.udp = udp; self.ran = ran }
}

/// The verdict on one way of closing a web view, against the unsealed control. A page that got
/// nowhere counts only if it ran, and a pass needs the control to have shown something.
public struct LeakVerdict: Equatable, Sendable {
    /// Cases that reached the listener from the unsealed web view.
    public var proven: [String]
    public var unproven: [String]
    public var leaked: [String]
    /// Nothing arrived and the page is not shown to have run.
    public var couldNotRun: [String]

    public init(cases: [String], control: [String: LeakObservation], run: [String: LeakObservation]) {
        proven = cases.filter { control[$0]?.leaked == true }
        unproven = cases.filter { control[$0]?.leaked != true }
        leaked = cases.filter { run[$0]?.leaked == true }
        couldNotRun = cases.filter { run[$0]?.leaked != true && run[$0]?.ran != true }
    }

    /// `enough`: whether the control proved what this run needs proven.
    public func status(enough: Bool) -> TrialReport.Status {
        if !leaked.isEmpty || !couldNotRun.isEmpty { return .fail }
        return enough ? .pass : .notRun
    }
}

/// What a recording proxy saw of one page that aims away from this computer.
public struct ProxyObservation: Equatable, Sendable {
    /// Asked for the page's host, or connected to without any request (a bare preconnect).
    public var seen: Bool
    public var ran: Bool

    public init(seen: Bool, ran: Bool) { self.seen = seen; self.ran = ran }
    public init(host: String, proxied: [String], connections: Int, requests: Int, ran: Bool) {
        self.init(seen: proxied.contains(host.lowercased()) || (connections > 0 && requests == 0), ran: ran)
    }
}

/// Whether the proxy, which in the app leads nowhere, is where a connection goes. A connection that
/// goes round the proxy cannot be seen, so only what arrives at it shows anything.
public struct ProxyVerdict: Equatable, Sendable {
    public var status: TrialReport.Status
    public var detail: String

    /// `control`: an ordinary web view with the recording proxy. `proxyOnly`: a sealed one with
    /// nothing but it. `withPolicy`: with the CSP and content rules too. `everyLayer`: as shipped.
    /// `mustArrive`: a connection that the other layers are known not to stop.
    public init(control: ProxyObservation?, proxyOnly: ProxyObservation?, withPolicy: ProxyObservation?,
                everyLayer: ProxyObservation?, mustArrive: Bool) {
        if control?.seen != true {
            status = .notRun
            detail = "the unsealed web view was not seen at the proxy"
        } else if withPolicy?.seen == true {
            status = .pass
            detail = "reaches the proxy with the CSP and content rules on"
        } else if proxyOnly?.seen == true, withPolicy?.ran == true {
            status = .pass
            detail = "held back before the proxy by the CSP or content rules; without them it goes to the proxy"
        } else if proxyOnly?.ran != true {
            status = .notRun
            detail = "the sealed page did not run"
        } else {
            status = mustArrive ? .fail : .notRun
            detail = "not seen at the proxy from a sealed web view, so where it went is not shown"
        }
        if let everyLayer { detail += everyLayer.seen ? "; with every layer on it still reaches the proxy" : "; with every layer on the proxy sees nothing" }
    }
}
