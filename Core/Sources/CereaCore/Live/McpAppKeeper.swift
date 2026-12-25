import Foundation

/// Which tools' pages keep running: those near the visible part of the chat, those that ask
/// something, and a few of the ones seen last.
public struct McpAppKeeper: Sendable {
    public static let limit = 4

    /// The pages that run, the one seen least recently first.
    public private(set) var running: [String] = []
    public private(set) var near: Set<String> = []

    public init() {}

    /// A page is near the visible part, or has just left it: either way it was seen now.
    public mutating func seen(_ id: String, near isNear: Bool) {
        let was = near.contains(id)
        if isNear { near.insert(id) } else { near.remove(id) }
        guard isNear || was, let index = running.firstIndex(of: id) else { return }
        running.append(running.remove(at: index))
    }

    public mutating func started(_ id: String) {
        running.removeAll { $0 == id }
        running.append(id)
    }

    /// The pages to let go, which are no longer counted. `holding`: those that must stay.
    public mutating func release(holding: Set<String>) -> [String] {
        var out: [String] = []
        for id in running where running.count - out.count > Self.limit && !near.contains(id) && !holding.contains(id) {
            out.append(id)
        }
        running.removeAll { out.contains($0) }
        return out
    }
}
