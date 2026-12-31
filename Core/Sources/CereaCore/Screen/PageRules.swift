/// Which row's title is being edited: one field at a time, in the list it was asked from.
public struct SessionRename: Equatable, Sendable {
    public var ref: AgentRef
    /// The sidebar's row under "Computers", not the one in the list by date.
    public var inComputers: Bool
    /// The row of the Computers page that is edited; nil: a row of the sidebar.
    public var onPage: ComputersRow?

    public init(ref: AgentRef, inComputers: Bool, onPage: ComputersRow? = nil) {
        self.ref = ref; self.inComputers = inComputers; self.onPage = onPage
    }

    /// A session can stand on the page twice: among those that wait, and under its folder.
    public enum ComputersRow: Equatable, Sendable { case waiting, folder }
}

/// What the window shows, as far as the chat or session under a page goes.
public enum ShownPlace: Equatable, Sendable {
    case conversation, settings, page

    /// Whether the chat or session stays underneath, as it was. Settings is looked at and left again,
    /// so a message being edited, the side panel and a dictation wait under it. Any other page takes
    /// their place. `kept`: it was underneath before the move.
    public static func keepsConversation(_ kept: Bool, from old: ShownPlace, to new: ShownPlace) -> Bool {
        new == .settings && (old == .conversation || (old == .settings && kept))
    }
}

/// Forms left with something typed in them, to be found again. One that was not changed is not kept.
public struct FormShelf<Form> {
    private var kept: [String: Form] = [:]
    public init() {}

    /// Puts away the form of `id`, nil for one that makes something new.
    public mutating func put(_ form: Form, for id: String?, dirty: Bool) {
        if dirty { kept[id ?? ""] = form }
    }
    public mutating func take(_ id: String?) -> Form? { kept.removeValue(forKey: id ?? "") }
    public func has(_ id: String?) -> Bool { kept[id ?? ""] != nil }
}

/// The changes on "Coding agents" that restart this Mac's connection.
public enum RestartingChange: Equatable, Sendable {
    case plan(Bool), search(Bool), restart

    /// The switch "Disable Vibe's web search": the engine is told whether search is on.
    public static func webSearchSwitch(disabled: Bool) -> RestartingChange { .search(!disabled) }
}

extension AutoApproval {
    /// Whether a model is there to decide anything: one is chosen, and neither the server's switches
    /// nor its failures keep it out.
    public func modelDecides(chosen: String, failing: Bool) -> Bool {
        !chosen.isEmpty && killSwitchOn != true && deploymentEnabled != false && !failing
    }
}
