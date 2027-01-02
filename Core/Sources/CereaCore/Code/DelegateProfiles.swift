#if os(macOS) || os(Linux)
import Foundation
import Observation

/// A computer's profiles for delegated work, as it answers.
struct DelegateProfileSet: Decodable {
    struct Profile: Decodable, Equatable, Sendable {
        var name: String
        var modelId: String
        /// galopin's name for the agent that runs it; absent from a galopin or a server without several.
        var engine: String?
    }
    var defaultProfile: String?
    @Lossy var profiles: [Profile]
}

extension CereaClient {
    func delegateProfiles(computer: String) async throws -> DelegateProfileSet {
        try await decode(Call(path: ["agents", "profiles"], query: [("computerId", computer)], timeout: Self.computerWait))
    }

    /// Replaces the whole set; answers what the computer kept.
    func setDelegateProfiles(computer: String, default chosen: String?,
                             profiles: [DelegateProfileSet.Profile]) async throws -> DelegateProfileSet {
        let list = profiles.map { profile in
            var item: [String: JSONValue] = ["name": .string(profile.name), "modelId": .string(profile.modelId)]
            if let engine = profile.engine, !engine.isEmpty { item["engine"] = .string(engine) }
            return JSONValue.object(item)
        }
        return try await decode(Call(method: "PUT", path: ["agents", "profiles"],
                                     body: try Self.json(["computerId": .string(computer),
                                                          "defaultProfile": chosen.map(JSONValue.string) ?? .null,
                                                          "profiles": .array(list)]),
                                     timeout: Self.computerWait))
    }
}

/// Why a computer's profiles can't be edited now.
public enum DelegateProfilesUnavailable: Equatable, Sendable {
    case offline
    /// Its galopin is from before profiles.
    case tooOld
    /// Enrolled without agent tools: there is nothing to delegate with.
    case toolsOff

    public static func of(_ computer: AgentComputer) -> DelegateProfilesUnavailable? {
        if computer.status != .online { return .offline }
        if computer.abilities.delegateProfiles { return nil }
        return computer.abilities.agentTools ? .tooOld : .toolsOff
    }
}

/// What keeps a set from being saved.
public enum DelegateProfileFault: Equatable, Sendable {
    case noName
    case invalidName(String)
    case twice(String)
    case noModel(String)
}

/// What the sheet opens on.
public enum DelegateProfileEdit: Equatable, Sendable {
    case new
    case named(String)
}

/// The profiles of one computer while they are edited: a local copy, saved as a whole.
@MainActor
@Observable
public final class DelegateProfilesModel {
    public struct Row: Identifiable, Equatable, Sendable {
        /// The name changes as it is typed.
        public let id: Int
        public var name: String
        public var model: String
        /// galopin's name for its agent; empty on a computer without several.
        public var engine: String
    }

    /// An entry of a row's model menu.
    public struct Option: Identifiable, Equatable, Sendable {
        public let id: String
        public let label: String
        /// Its agent's list was read and does not have it.
        public var notOffered = false
    }

    /// An entry of a row's agent menu.
    public struct AgentOption: Identifiable, Equatable, Sendable {
        /// galopin's name for it.
        public let id: String
        public let name: String
        public var running = true
    }

    public static let most = 32

    public private(set) var phase = CodePhase.loading
    public private(set) var rows: [Row] = []
    public private(set) var defaultRow: Int?
    /// The agents a profile can name, the default first; empty on a computer without several.
    public private(set) var agents: [AgentEngine] = []
    /// Models by the id of the agent that offers them.
    public private(set) var offered: [String: [AgentEngineModel]] = [:]
    /// The agents whose models could not be read, by name.
    public private(set) var unread: [String] = []
    /// The row to put the cursor in, for what the sheet opened on.
    public private(set) var focus: Int?
    public private(set) var saving = false
    /// Why the last save was not taken.
    public private(set) var problem: CodeProblem?
    public private(set) var saved = false
    /// The computer's set was no longer the one loaded here, so nothing was sent. Saving again replaces it.
    public private(set) var changedThere = false

    /// The computer's set as last read or written.
    private struct Held: Equatable {
        var profiles: [String: DelegateProfileSet.Profile]
        var chosen: String?

        init(_ list: [DelegateProfileSet.Profile], chosen: String?) {
            profiles = Dictionary(list.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            self.chosen = chosen.flatMap { profiles[$0] == nil ? nil : $0 }
        }
        init(_ set: DelegateProfileSet) { self.init(set.profiles, chosen: set.defaultProfile) }
    }

    @ObservationIgnored private var held: Held?
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private let context: PageContext
    @ObservationIgnored public let computer: String
    /// The computer says it runs several agents.
    @ObservationIgnored private let several: Bool
    /// The agent whose models a computer without several offers.
    @ObservationIgnored private var only = "opencode"
    @ObservationIgnored private var edit: DelegateProfileEdit?

    public init(_ context: PageContext, computer: String, several: Bool = false, edit: DelegateProfileEdit? = nil) {
        self.context = context; self.computer = computer; self.several = several; self.edit = edit
    }

    private struct Read: Sendable {
        var set: DelegateProfileSet
        var engines: [AgentEngine]
        var offered: [String: [AgentEngineModel]]
        var unread: [String]
    }

    public func load() async {
        phase = .loading
        problem = nil
        saved = false
        changedThere = false
        let client = context.client, id = computer
        let older = context.revision < CereaClient.severalAgentsRevision
        let many = several && !older
        let found = await context.code { () async throws -> Read in
            let set = try await client.delegateProfiles(computer: id)
            let engines = try await client.agentEngines(computer: id)
            let asked = many ? engines.map(\.id) : [engines.first?.id ?? "opencode"]
            var offered: [String: [AgentEngineModel]] = [:], unread: [String] = []
            for engine in asked {
                do {
                    offered[engine] = try await client.agentModels(computer: id, engine: engine, workspace: nil)
                } catch let error as SignInError {
                    throw error
                } catch {
                    // Against an older server the sheet fails, with "Try Again".
                    if older { throw error }
                    unread.append(engine)
                }
            }
            return Read(set: set, engines: engines, offered: offered, unread: unread)
        }
        switch found {
        case .success(let read):
            agents = many ? read.engines : []
            only = read.engines.first?.id ?? "opencode"
            offered = read.offered
            unread = read.unread.map(ComputerAgents.label)
            take(read.set)
            phase = .ready
            open()
        case .failure(let failed): phase = .failed(failed)
        case nil: break
        }
    }

    private func open() {
        switch edit {
        case .new:
            add()
            focus = rows.last?.id
        case .named(let name): focus = rows.first { $0.name == name }?.id
        case nil: break
        }
        edit = nil
    }

    private var defaultEngine: String { agents.first.flatMap { ComputerAgents.engine(of: $0) } ?? "" }
    private var runningEngines: [String] { agents.map { ComputerAgents.engine(of: $0) ?? "" } }

    /// With one agent there is nothing to choose, unless a profile names another one.
    public var choosesAgent: Bool {
        let running = runningEngines
        return agents.count > 1 || rows.contains { !$0.engine.isEmpty && !running.contains($0.engine) }
    }

    /// The models of the agent that runs a row; none when that agent is not running.
    private func models(of engine: String) -> [AgentEngineModel] {
        if agents.isEmpty { return offered[only] ?? [] }
        guard let agent = ComputerAgents.agent(engine: engine, in: agents) else { return [] }
        return offered[agent.id] ?? []
    }

    /// A saved model that is not listed stays chosen, so that saving never changes it unasked.
    public func options(_ row: Row) -> [Option] {
        let models = models(of: row.engine)
        var out = models.map { Option(id: $0.id, label: $0.label.isEmpty ? $0.id : $0.label) }
        guard !row.model.isEmpty, !models.contains(where: { $0.id == row.model }) else { return out }
        // The same model under the other form of its id.
        if let same = ComputerAgents.profileModel(models, row.model), let i = out.firstIndex(where: { $0.id == same.id }) {
            out[i] = Option(id: row.model, label: out[i].label)
            return out
        }
        return [Option(id: row.model, label: row.model, notOffered: !models.isEmpty)] + out
    }

    /// The running agents, and the one the row names when that is not one.
    public func agentOptions(_ row: Row) -> [AgentOption] {
        var out = agents.map { AgentOption(id: ComputerAgents.engine(of: $0) ?? "", name: ComputerAgents.label($0.id)) }
        if !row.engine.isEmpty, !out.contains(where: { $0.id == row.engine }) {
            out.append(AgentOption(id: row.engine, name: row.engine, running: false))
        }
        return out
    }

    /// The agent a new row starts on: the default, or one whose models could be read.
    private var newEngine: String? {
        ([defaultEngine] + runningEngines).first { !models(of: $0).isEmpty }
    }

    private func take(_ set: DelegateProfileSet) {
        let fallback = defaultEngine
        rows = set.profiles.map { profile in
            serial += 1
            return Row(id: serial, name: profile.name, model: profile.modelId, engine: profile.engine ?? fallback)
        }
        defaultRow = rows.first { $0.name == set.defaultProfile }?.id
        held = Held(set)
    }

    /// Lower case, spaces as "-", and no leading "-" or "_": what a phone or an autocorrection
    /// typed is folded into the allowed form rather than refused.
    public static func normalised(_ name: String) -> String {
        let joined = name.lowercased().split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace)
            .joined(separator: "-")
        return String(joined.drop { $0 == "-" || $0 == "_" })
    }

    static func valid(_ name: String) -> Bool {
        name.range(of: "^[a-z0-9][a-z0-9_-]{0,31}$", options: .regularExpression) != nil && !name.contains("\n")
    }

    public var fault: DelegateProfileFault? {
        var seen: Set<String> = []
        for row in rows {
            if !Self.valid(row.name) { return row.name.isEmpty ? .noName : .invalidName(row.name) }
            if !seen.insert(row.name).inserted { return .twice(row.name) }
            if row.model.isEmpty { return .noModel(row.name) }
        }
        return nil
    }

    public var editable: Bool { phase == .ready && !saving }
    public var canAdd: Bool { editable && rows.count < Self.most && newEngine != nil }
    public var canSave: Bool { editable && fault == nil }

    public func add() {
        guard canAdd, let engine = newEngine else { return }
        serial += 1
        rows.append(Row(id: serial, name: "", model: models(of: engine).first?.id ?? "", engine: engine))
        saved = false
    }

    public func remove(_ id: Int) {
        guard editable else { return }
        rows.removeAll { $0.id == id }
        if defaultRow == id { defaultRow = nil }
        saved = false
    }

    public func rename(_ id: Int, to name: String) {
        guard editable, let i = rows.firstIndex(where: { $0.id == id }) else { return }
        let next = Self.normalised(name)
        if rows[i].name != next { rows[i].name = next; saved = false }
    }

    public func setModel(_ id: Int, _ model: String) {
        guard editable, let i = rows.firstIndex(where: { $0.id == id }), rows[i].model != model else { return }
        rows[i].model = model
        saved = false
    }

    /// Another agent: the model is kept where it offers it, else its first.
    public func setEngine(_ id: Int, _ engine: String) {
        guard editable, let i = rows.firstIndex(where: { $0.id == id }), rows[i].engine != engine else { return }
        let models = models(of: engine)
        rows[i].engine = engine
        rows[i].model = ComputerAgents.profileModel(models, rows[i].model)?.id ?? models.first?.id ?? rows[i].model
        saved = false
    }

    public func setDefault(_ id: Int?) {
        guard editable, defaultRow != id else { return }
        defaultRow = id
        saved = false
    }

    public func save() async {
        guard canSave else { return }
        saving = true
        problem = nil
        saved = false
        changedThere = false
        defer { saving = false }
        let client = context.client, id = computer
        let chosen = rows.first { $0.id == defaultRow }?.name
        let list = rows.map {
            DelegateProfileSet.Profile(name: $0.name, modelId: $0.model, engine: $0.engine.isEmpty ? nil : $0.engine)
        }
        let read = { try await client.delegateProfiles(computer: id) }
        // The whole set is replaced: what someone else changed since it was loaded is said first.
        switch await context.code(read) {
        case .success(let there):
            let now = Held(there)
            if now != held {
                held = now
                changedThere = true
                return
            }
        case .failure(let failed): return problem = failed
        case nil: return
        }
        switch await context.code({ try await client.setDelegateProfiles(computer: id, default: chosen, profiles: list) }) {
        case .success(let kept):
            take(kept)
            saved = true
        case .failure(let failed):
            problem = failed
            // It may have been done: saved when the computer has what was sent. Else what was typed stays.
            if failed == .unsure || failed == .offline, case .success(let now)? = await context.code(read),
               Held(now) == Held(list, chosen: chosen) {
                take(now)
                problem = nil
                saved = true
            }
        case nil: break
        }
    }
}
#endif
