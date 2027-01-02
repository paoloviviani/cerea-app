import Foundation

/// A coding agent found on a computer, running or not.
public struct InstalledAgent: Decodable, Hashable, Sendable, Identifiable {
    public enum State: String, Sendable { case ready, starting, failed }
    public enum Setup: String, Sendable { case cerea, own }
    /// `conflict`: another entry of the agent's has their name.
    public enum Tools: String, Sendable { case installed, missing, conflict }
    /// galopin's name for it: `opencode`, `vibe`, `goose`, `claude`.
    public var engine: String
    public var name: String
    /// The agent it runs as, once it runs.
    public var engineId: String?
    public var version: String?
    public var isDefault: Bool
    public var state: Open<State>
    /// What is wrong with it.
    public var detail: String?
    /// Whose settings it runs on. Nil from a galopin that knows only Cerea's.
    public var setup: Open<Setup>?
    public var canChangeSetup: Bool
    /// Cerea's tools in the agent's own settings, for when it is started in a terminal. Nil where they
    /// can't be added.
    public var tools: Open<Tools>?
    public var id: String { engine }

    public init(engine: String, name: String, engineId: String? = nil, version: String? = nil, isDefault: Bool = false,
                state: State = .ready, detail: String? = nil, setup: Setup? = nil, canChangeSetup: Bool = false,
                tools: Tools? = nil) {
        self.engine = engine; self.name = name; self.engineId = engineId; self.version = version
        self.isDefault = isDefault; self.state = Open(state); self.detail = detail
        self.setup = setup.map { Open($0) }; self.canChangeSetup = canChangeSetup; self.tools = tools.map { Open($0) }
    }

    private enum Key: String, CodingKey { case engine, name, engineId, version, isDefault = "default", state, detail, setup, canChangeSetup, tools }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        engine = try c.decode(String.self, forKey: .engine)
        name = (try? c.decode(String.self, forKey: .name)) ?? engine
        engineId = try? c.decode(String.self, forKey: .engineId)
        version = try? c.decode(String.self, forKey: .version)
        isDefault = (try? c.decode(Bool.self, forKey: .isDefault)) ?? false
        state = (try? c.decode(Open<State>.self, forKey: .state)) ?? Open(raw: "")
        detail = try? c.decode(String.self, forKey: .detail)
        setup = try? c.decode(Open<Setup>.self, forKey: .setup)
        canChangeSetup = (try? c.decode(Bool.self, forKey: .canChangeSetup)) ?? false
        tools = try? c.decode(Open<Tools>.self, forKey: .tools)
    }
}

private struct InstalledAgents: Decodable { @Lossy var items: [InstalledAgent] }

extension CereaClient {
    /// The revision of the contract from which a computer runs several coding agents.
    public static let severalAgentsRevision = 10

    /// Only where the computer's `capabilities.agents` is true.
    public func installedAgents(computer: String) async throws -> [InstalledAgent] {
        let answer: InstalledAgents = try await decode(Call(path: ["agents", "installed"],
                                                            query: [("computerId", computer)],
                                                            timeout: Self.computerWait))
        return answer.items
    }

    /// The agent must be ready. The computer connects again, so it is offline for a moment.
    public func setDefaultAgent(computer: String, engine: String) async throws -> [InstalledAgent] {
        try await changeAgent(computer, engine, [], [:])
    }

    /// Where `canChangeSetup` is true. The agent restarts; `conflict` while one of its sessions works.
    public func setAgentSetup(computer: String, engine: String, _ setup: InstalledAgent.Setup) async throws -> [InstalledAgent] {
        try await changeAgent(computer, engine, ["setup"], ["setup": .string(setup.rawValue)])
    }

    /// Adds Cerea's tools to the agent's own settings, or removes them.
    public func setAgentTools(computer: String, engine: String, install: Bool) async throws -> [InstalledAgent] {
        try await changeAgent(computer, engine, ["tools"], ["install": .bool(install)])
    }

    private func changeAgent(_ computer: String, _ engine: String, _ path: [String],
                             _ more: [String: JSONValue]) async throws -> [InstalledAgent] {
        let body = more.merging(["computerId": .string(computer), "engine": .string(engine)]) { $1 }
        let answer: InstalledAgents = try await decode(Call(method: "PUT", path: ["agents", "installed"] + path,
                                                            body: try Self.json(body), timeout: Self.computerWait))
        return answer.items
    }
}
