#if os(macOS) || os(Linux)
import Foundation
import Observation

/// The agents and delegate profiles of one computer, as its block on the Computers page shows them.
@MainActor
@Observable
public final class ComputerAgentsModel {
    public struct Profile: Identifiable, Equatable, Sendable {
        public let name: String
        public let isDefault: Bool
        /// The agent that runs it, by name.
        public let agent: String
        public let model: String
        public var id: String { name }
    }

    public enum Refreshed: Equatable, Sendable { case reading, models(Int) }

    public private(set) var agents: [InstalledAgent]
    public private(set) var changing = false
    /// What the last read or change said.
    public private(set) var problem: CodeProblem?
    /// What "Refresh Models" found, by `engine`.
    public private(set) var refreshed: [String: Refreshed] = [:]
    private var kept: DelegateProfileSet?
    /// Models by the id of the agent that offers them.
    private var listed: [String: [AgentEngineModel]] = [:]

    /// The computer keeps profiles.
    @ObservationIgnored private var keepsProfiles: Bool
    /// An answer to an older read is dropped.
    @ObservationIgnored private var reading = 0
    /// How often each agent's settings were changed here.
    @ObservationIgnored private var setups: [String: Int] = [:]
    /// How often the models were refreshed, by the agent's id.
    @ObservationIgnored private var refreshes: [String: Int] = [:]
    @ObservationIgnored private let context: PageContext
    @ObservationIgnored public let computer: String
    @ObservationIgnored private let pacing: Pacing
    /// Reads the computers again.
    @ObservationIgnored private let refresh: @MainActor () -> Void

    public init(_ context: PageContext, computer: String, running: [RunningAgent], profiles: Bool,
                pacing: Pacing = .real, refresh: @escaping @MainActor () -> Void = {}) {
        self.context = context; self.computer = computer; self.pacing = pacing; self.refresh = refresh
        keepsProfiles = profiles
        // What the computer said when it connected, until the lists arrive.
        agents = running.enumerated().map { i, agent in
            InstalledAgent(engine: ComputerAgents.engine(of: agent) ?? agent.id, name: ComputerAgents.label(agent.id),
                           engineId: agent.id, isDefault: i == 0)
        }
    }

    /// Whether the profiles were read: only then are they listed and counted.
    public var hasProfiles: Bool { kept != nil }

    public var profiles: [Profile] {
        guard let kept else { return [] }
        return kept.profiles.map { profile in
            let agent: InstalledAgent? = if let engine = profile.engine, !engine.isEmpty {
                agents.first { $0.engine == engine }
            } else {
                agents.first { $0.isDefault }
            }
            let models = agent?.engineId.flatMap { listed[$0] } ?? []
            return Profile(name: profile.name, isDefault: kept.defaultProfile == profile.name,
                           agent: agent?.name ?? profile.engine.map(ComputerAgents.label) ?? "",
                           model: ComputerAgents.profileModel(models, profile.modelId)?.label ?? profile.modelId)
        }
    }

    public var starting: Bool { agents.contains { $0.state == .starting } }

    private struct Read: Sendable {
        var agents: [InstalledAgent]
        var profiles: DelegateProfileSet?
    }

    public func load(profiles: Bool? = nil) async {
        if let profiles { keepsProfiles = profiles }
        reading += 1
        let mine = reading, client = context.client, id = computer, keeps = keepsProfiles
        let found = await context.code { () async throws -> Read in
            let agents = try await client.installedAgents(computer: id)
            var profiles: DelegateProfileSet?
            if keeps { profiles = try await client.delegateProfiles(computer: id) }
            return Read(agents: agents, profiles: profiles)
        }
        guard mine == reading else { return }
        switch found {
        case .success(let read):
            agents = read.agents
            kept = read.profiles
            problem = nil
            // The lists are shown; the models' names follow.
            if read.profiles?.profiles.isEmpty == false { await readModels(of: read.agents, mine: mine) }
        case .failure(let failed): problem = failed
        case nil: break
        }
    }

    private func readModels(of agents: [InstalledAgent], mine: Int) async {
        let client = context.client, id = computer, before = refreshes
        let found = await withTaskGroup(of: (String, [AgentEngineModel]?).self,
                                        returning: [String: [AgentEngineModel]].self) { group in
            for engine in agents.compactMap(\.engineId) {
                group.addTask {
                    (engine, try? await client.agentModels(computer: id, engine: engine, workspace: nil))
                }
            }
            var out: [String: [AgentEngineModel]] = [:]
            for await (engine, models) in group { out[engine] = models }
            return out
        }
        guard mine == reading else { return }
        // One refreshed since has the newer list.
        listed = found.merging(listed.filter { refreshes[$0.key] != before[$0.key] }) { _, newer in newer }
    }

    /// While an agent starts, every 4 seconds. Cancelled with the view that runs it.
    public func poll() async {
        while starting, !context.closed {
            do { try await pacing.sleep(4) } catch { return }
            guard !Task.isCancelled else { return }
            let client = context.client, id = computer, before = reading
            guard case .success(let now)? = await context.code({ try await client.installedAgents(computer: id) }),
                  before == reading else { continue }
            if now.contains(where: { $0.state == .starting }) {
                agents = now
            } else {
                await load()
                refresh()
            }
        }
    }

    public func makeDefault(agent engine: String) async {
        let client = context.client, id = computer
        await change(restarts: true) { try await client.setDefaultAgent(computer: id, engine: engine) }
    }

    /// The agent asks its providers again. Another agent can be read meanwhile.
    public func refreshModels(_ agent: InstalledAgent) async {
        guard !changing, let id = agent.engineId, refreshed[agent.engine] != .reading else { return }
        let engine = agent.engine, client = context.client, computer = computer, setup = setups[engine, default: 0]
        refreshed[engine] = .reading
        problem = nil
        let found = await context.code {
            try await client.agentModels(computer: computer, engine: id, workspace: nil, refresh: true)
        }
        // Its settings changed meanwhile: this is the list of the others.
        guard setups[engine, default: 0] == setup else { return }
        switch found {
        case .success(let models):
            listed[id] = models
            refreshes[id, default: 0] += 1
            refreshed[engine] = .models(models.count)
        case .failure(let failed):
            refreshed[engine] = nil
            problem = failed == .unsure ? .unanswered : failed
        case nil: refreshed[engine] = nil
        }
    }

    /// The agent restarts: it is read until it is ready again.
    public func use(_ setup: InstalledAgent.Setup, for engine: String) async {
        let client = context.client, id = computer
        guard !changing else { return }
        // A refresh that still runs is of the list of before.
        setups[engine, default: 0] += 1
        if refreshed[engine] == .reading { refreshed[engine] = nil }
        let changed = await change(restarts: true) {
            try await client.setAgentSetup(computer: id, engine: engine, setup)
        }
        if changed || problem == .unsure { refreshed[engine] = nil }
    }

    public func tools(_ install: Bool, for engine: String) async {
        let client = context.client, id = computer
        await change(restarts: false) { try await client.setAgentTools(computer: id, engine: engine, install: install) }
    }

    /// Whether it was done.
    @discardableResult
    private func change(restarts: Bool, _ ask: @escaping @Sendable () async throws -> [InstalledAgent]) async -> Bool {
        guard !changing else { return false }
        changing = true
        problem = nil
        defer { changing = false }
        switch await context.code(ask) {
        case .success(let now):
            reading += 1
            agents = now
            guard restarts else { return true }
            // The computer connects again before it says its new default.
            Task { [pacing, refresh] in
                try? await pacing.sleep(1.5)
                refresh()
            }
            return true
        case .failure(let failed): problem = failed
        case nil: break
        }
        return false
    }

    public func makeDefault(profile name: String) async {
        await change { set in (name, set.profiles) }
    }

    public func remove(profile name: String) async {
        await change { set in (set.defaultProfile == name ? nil : set.defaultProfile, set.profiles.filter { $0.name != name }) }
    }

    /// The whole set is replaced, so it is read again just before.
    private func change(_ edit: (DelegateProfileSet) -> (String?, [DelegateProfileSet.Profile])) async {
        guard !changing else { return }
        changing = true
        problem = nil
        defer { changing = false }
        let client = context.client, id = computer
        let current: DelegateProfileSet
        switch await context.code({ try await client.delegateProfiles(computer: id) }) {
        case .success(let read): current = read
        case .failure(let failed): return problem = failed
        case nil: return
        }
        let (chosen, list) = edit(current)
        switch await context.code({ try await client.setDelegateProfiles(computer: id, default: chosen, profiles: list) }) {
        case .success(let written):
            reading += 1
            kept = written
        case .failure(let failed): problem = failed
        case nil: break
        }
    }
}
#endif
