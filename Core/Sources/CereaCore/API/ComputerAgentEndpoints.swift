import Foundation

/// A coding agent found on a computer, running or not.
public struct InstalledAgent: Decodable, Hashable, Sendable, Identifiable {
    public enum State: String, Sendable { case ready, starting, failed }
    /// galopin's name for it: `opencode`, `vibe`, `goose`.
    public var engine: String
    public var name: String
    /// The agent it runs as, once it runs.
    public var engineId: String?
    public var version: String?
    public var isDefault: Bool
    public var state: Open<State>
    /// What is wrong with it.
    public var detail: String?
    /// It has the delegation skill.
    public var skill: Bool
    public var id: String { engine }

    public init(engine: String, name: String, engineId: String? = nil, version: String? = nil, isDefault: Bool = false,
                state: State = .ready, detail: String? = nil, skill: Bool = false) {
        self.engine = engine; self.name = name; self.engineId = engineId; self.version = version
        self.isDefault = isDefault; self.state = Open(state); self.detail = detail; self.skill = skill
    }

    private enum Key: String, CodingKey { case engine, name, engineId, version, isDefault = "default", state, detail, skill }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        engine = try c.decode(String.self, forKey: .engine)
        name = (try? c.decode(String.self, forKey: .name)) ?? engine
        engineId = try? c.decode(String.self, forKey: .engineId)
        version = try? c.decode(String.self, forKey: .version)
        isDefault = (try? c.decode(Bool.self, forKey: .isDefault)) ?? false
        state = (try? c.decode(Open<State>.self, forKey: .state)) ?? Open(raw: "")
        detail = try? c.decode(String.self, forKey: .detail)
        skill = (try? c.decode(Bool.self, forKey: .skill)) ?? false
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
        let answer: InstalledAgents = try await decode(Call(method: "PUT", path: ["agents", "installed"],
                                                            body: try Self.json(["computerId": .string(computer),
                                                                                 "engine": .string(engine)]),
                                                            timeout: Self.computerWait))
        return answer.items
    }
}
