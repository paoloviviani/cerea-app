import Foundation

/// An agent that runs on a computer. A galopin with several says them default first; an older one
/// says just the one it runs.
public protocol AgentBackend {
    var id: String { get }
    /// galopin's name for it, when it says it.
    var engine: String? { get }
}

public struct RunningAgent: AgentBackend, Hashable, Sendable, Identifiable {
    public var id: String
    public var engine: String?
    /// A session of it can be held to Plan. The computer says when it can't.
    public var plan: Bool
    public init(id: String, engine: String? = nil, plan: Bool = true) {
        self.id = id; self.engine = engine; self.plan = plan
    }
}

/// Which of a computer's agents something is about, as on the web.
public enum ComputerAgents {
    /// The name galopin files an agent under (`opencode`, `vibe`, `goose`, `claude`), nil for another.
    public static func key(_ id: String) -> String? {
        var name = id.lowercased()
        if name.hasPrefix("acp:") { name = String(name.dropFirst(4)) }
        switch name {
        case "opencode": return "opencode"
        case "goose": return "goose"
        case "@mistralai/mistral-vibe", "mistral-vibe", "vibe": return "vibe"
        case "@agentclientprotocol/claude-agent-acp", "claude", "claude code": return "claude"
        default: return nil
        }
    }

    public static func label(_ id: String) -> String {
        switch key(id) {
        case "opencode": "opencode"
        case "goose": "goose"
        case "vibe": "Mistral Vibe"
        case "claude": "Claude Code"
        default: id
        }
    }

    public static func engine(of agent: some AgentBackend) -> String? {
        if let engine = agent.engine, !engine.isEmpty { return engine }
        return key(agent.id)
    }

    /// The agent `id` names, else the computer's default.
    public static func agent<Agent: AgentBackend>(_ id: String?, in agents: [Agent]) -> Agent? {
        agents.first { $0.id == id } ?? agents.first
    }

    /// The running agent by galopin's name for it; no name is the default.
    public static func agent<Agent: AgentBackend>(engine: String?, in agents: [Agent]) -> Agent? {
        guard let engine, !engine.isEmpty else { return agents.first }
        return agents.first { Self.engine(of: $0) == engine }
    }

    /// The offered model a saved one means: one of the server's own is also listed as `pystino/` and
    /// its id.
    public static func offeredModel(_ models: [AgentEngineModel], _ saved: String) -> AgentEngineModel? {
        models.first { $0.id == saved } ?? models.first { $0.id == "pystino/" + saved }
    }

    /// The same for a profile's model, which may be written either way.
    public static func profileModel(_ models: [AgentEngineModel], _ saved: String) -> AgentEngineModel? {
        if let exact = models.first(where: { $0.id == saved }) { return exact }
        if let offered = offeredModel(models, saved) { return offered }
        guard saved.hasPrefix("pystino/") else { return nil }
        return offeredModel(models, String(saved.dropFirst("pystino/".count)))
    }
}
