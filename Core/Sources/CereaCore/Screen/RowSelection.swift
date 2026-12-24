import Foundation

/// Several rows chosen at once in a list, as on the Mac: ⌘-click adds or removes one, ⇧-click takes
/// everything from the last one clicked.
public struct RowSelection: Equatable, Sendable {
    public private(set) var ids: Set<String> = []
    /// Where a ⇧-click starts from.
    private var anchor: String?

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }
    public var count: Int { ids.count }
    public func contains(_ id: String) -> Bool { ids.contains(id) }

    /// ⌘-click. `open` is the row the window shows: the first ⌘-click keeps it, as a Mac list does.
    public mutating func toggle(_ id: String, open: String? = nil) {
        if ids.isEmpty, let open, open != id { ids.insert(open) }
        if ids.remove(id) == nil { ids.insert(id) }
        anchor = id
    }

    /// ⇧-click: from the anchor (or the open row) to `id`, in the order shown.
    public mutating func extend(to id: String, in order: [String], open: String? = nil) {
        guard let end = order.firstIndex(of: id) else { return }
        let from = anchor ?? open
        guard let start = from.flatMap({ order.firstIndex(of: $0) }) else {
            ids.insert(id)
            anchor = id
            return
        }
        ids.formUnion(order[min(start, end)...max(start, end)])
        if anchor == nil { anchor = from }
    }

    public mutating func select(_ all: [String]) {
        ids = Set(all)
        anchor = nil
    }

    /// Rows that are no longer listed are no longer chosen: nothing is done to what is out of sight.
    public mutating func keep(only shown: [String]) {
        ids.formIntersection(shown)
        if let anchor, !shown.contains(anchor) { self.anchor = nil }
    }

    /// What stays chosen after an action: those it failed for, so that trying again is one click.
    public mutating func finished(failed: [String]) {
        ids = Set(failed)
        anchor = nil
    }

    public mutating func clear() {
        ids = []
        anchor = nil
    }
}
