import Foundation

#if !os(iOS)
/// The sessions of every computer as the start page of agents lists them: those that wait for the
/// user, those at work, and the latest of the rest. A computer that is offline says old news, so
/// its sessions are only ever recent.
public struct AgentStartGroups: Equatable, Sendable {
    public static let recentMost = 10

    public private(set) var waiting: [AgentRow] = []
    public private(set) var working: [AgentRow] = []
    public private(set) var recent: [AgentRow] = []

    public var isEmpty: Bool { waiting.isEmpty && working.isEmpty && recent.isEmpty }

    public init(sessions: [AgentRow], computers: [AgentComputer]) {
        let online = Set(computers.filter { $0.status == .online }.map(\.id))
        for row in sessions.sorted(by: { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }) {
            let there = online.contains(row.id.computer)
            if there, row.mark == .needsYou { waiting.append(row) }
            else if there, row.mark == .working { working.append(row) }
            else if recent.count < Self.recentMost { recent.append(row) }
        }
    }
}
#endif
