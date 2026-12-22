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
