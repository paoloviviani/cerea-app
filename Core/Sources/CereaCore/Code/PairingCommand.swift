import Foundation

/// A group the user can bill.
public struct BillingGroup: Equatable, Sendable, Identifiable {
    /// The group's name, which `--group` takes.
    public var id: String
    public var isDefault: Bool
    public init(id: String, isDefault: Bool = false) { self.id = id; self.isDefault = isDefault }
}

/// The pairing commands from `severalAgentsRevision` on, the same as the web interface prints. What
/// pairing always turns on has no choice here. `AgentEnrollment` is what an older server gets.
public struct AgentPairing: Equatable, Sendable {
    public enum Install: String, CaseIterable, Sendable {
        case auto, opencode, vibe, goose
        /// opencode is already on the computer: nothing is installed.
        case present
    }

    public var install = Install.auto
    /// Off keeps the engine's own providers.
    public var forceModels = true
    /// Empty: the user's default group, which the computer then follows.
    public var group = ""
    /// One folder a line.
    public var workspaceRoots = ""
    /// One pattern a line.
    public var fileDeny = ""

    public init() {}

    public var engine: String { install == .present ? "opencode" : install.rawValue }
    /// goose has no providers of its own.
    public var keepsOwnProviders: Bool { engine != "goose" && !forceModels }
    /// Each project's own opencode setup is loaded.
    public var loadsProjectSetup: Bool { engine == "opencode" || engine == "auto" }

    /// Several groups and no default: `--default-group` would be refused.
    public static func groupMustBeChosen(_ groups: [BillingGroup], group: String) -> Bool {
        groups.count > 1 && !groups.contains(where: \.isDefault) && group.isEmpty
    }

    private static func listed(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Each flag with its value, one to a line of the command.
    public var flags: [String] {
        var out = ["--engine \(engine)"]
        out.append(group.isEmpty ? "--default-group" : "--group " + AgentEnrollment.quoted(group))
        if keepsOwnProviders { out.append("--allow-opencode-provider") }
        out += Self.listed(workspaceRoots).map { "--workspace-root " + AgentEnrollment.quoted($0) }
        out += Self.listed(fileDeny).map { "--file-deny " + AgentEnrollment.quoted($0) }
        return out
    }

    /// `code` is a one-time pairing code, given to `enroll` alone.
    public func command(server: String, code: String? = nil) -> String {
        var server = server
        while server.hasSuffix("/") { server.removeLast() }
        var install = "curl -fsSL " + AgentEnrollment.quoted(server + "/galopin/install.sh")
            + " | sh -s -- --engine \(engine)"
        if self.install == .opencode { install += " --with-opencode" }
        var enroll = (["~/.local/bin/galopin enroll", "--cerea " + AgentEnrollment.quoted(server)] + flags)
            .joined(separator: " \\\n  ")
        if let code, !code.isEmpty { enroll = "GALOPIN_PAIR_CODE=" + AgentEnrollment.quoted(code) + " \\\n" + enroll }
        return [install, enroll, "~/.local/bin/galopin run"].joined(separator: " &&\n")
    }

    /// How many of the options under "Advanced" differ from where they start. A group that had to
    /// be chosen, outside it, is not one.
    public func advancedChanged(_ groups: [BillingGroup]) -> Int {
        let chosen = [!group.isEmpty, keepsOwnProviders, !Self.listed(workspaceRoots).isEmpty,
                      !Self.listed(fileDeny).isEmpty].filter { $0 }.count
        let required = groups.count > 1 && !groups.contains(where: \.isDefault) && !group.isEmpty
        return chosen - (required ? 1 : 0)
    }
}

#if os(macOS) || os(Linux)
import Observation

/// What the "Pair a Computer" sheet reads while it is open: the billing groups, and a one-time code
/// kept fresh so that the computer needs no confirmation.
@MainActor
@Observable
public final class PairingModel {
    public var choices = AgentPairing()
    public private(set) var groups: [BillingGroup] = []
    /// Until they are read, or could not be, the billing flag would be a guess.
    public private(set) var groupsRead = false
    public private(set) var code: String?
    /// A computer that was not paired when the sheet opened is now.
    public private(set) var arrived = false

    /// The computers paired when the sheet opened, from the first answer.
    @ObservationIgnored private var known: Set<String>?
    @ObservationIgnored private let context: PageContext
    @ObservationIgnored private let pacing: Pacing
    @ObservationIgnored private var minted = Date.distantPast
    @ObservationIgnored private var next = Date.distantPast

    /// A code lasts 15 minutes; a new one every 5 leaves whatever is copied at least 10, which is what
    /// the note promises. One that could not be renewed is not printed any more.
    static let renewAfter: TimeInterval = 300, retryAfter: TimeInterval = 60, checkEvery: TimeInterval = 5
    static let shownFor = renewAfter + 2 * checkEvery

    public init(_ context: PageContext, pacing: Pacing = .real) {
        self.context = context; self.pacing = pacing
    }

    public var needsGroup: Bool { AgentPairing.groupMustBeChosen(groups, group: choices.group) }

    /// The administrator allows only Pystino's models: nothing else is kept, whatever was chosen.
    public var modelsForced: Bool { context.ownModelsOff }

    /// The choices as the command has them.
    public var effective: AgentPairing {
        var out = choices
        if modelsForced { out.forceModels = true }
        return out
    }

    /// Nil while there is none to copy.
    public func command(server: String) -> String? {
        groupsRead && !needsGroup ? effective.command(server: server, code: code) : nil
    }

    /// Runs while the sheet is open.
    public func watch() async {
        await look()
        await readGroups()
        while !Task.isCancelled, !context.closed {
            await renew()
            do { try await pacing.sleep(Self.checkEvery) } catch { return }
            await look()
        }
    }

    func look() async {
        let client = context.client, context = context
        let found = await context.code { () async throws -> [AgentMachine] in
            try await context.all { try await client.agentMachines(cursor: $0) }
        }
        guard case .success(let machines)? = found else { return }
        let paired = Set(machines.filter {
            $0.pending != true && $0.agents?.used == true && $0.kind != "browser" && $0.kind != "cloud_environment"
                && $0.agents?.detail?.cloudEnvironmentId == nil
        }.map(\.id))
        guard let before = known else {
            known = paired
            return
        }
        if !paired.isSubset(of: before) { arrived = true }
    }

    /// A list that can't be read is left empty: the default group is then billed.
    func readGroups() async {
        guard !groupsRead else { return }
        let client = context.client, context = context
        let found = await context.code { () async throws -> [BillingAccount] in
            try await context.all { try await client.billingAccounts(cursor: $0) }
        }
        if case .success(let accounts)? = found {
            groups = accounts.map { BillingGroup(id: $0.id, isDefault: $0.isDefault == true) }
        }
        if !Task.isCancelled { groupsRead = true }
    }

    func renew() async {
        let now = pacing.now()
        // By the clock: a timer is late after the computer has slept.
        if code != nil, now.timeIntervalSince(minted) >= Self.shownFor { code = nil }
        guard now >= next else { return }
        let client = context.client
        switch await context.code({ try await client.pairingCode() }) {
        case .success(let made):
            code = made
            minted = now
            next = now.addingTimeInterval(Self.renewAfter)
        case .failure:
            // The command still works without one: the computer then waits for approval.
            code = nil
            next = now.addingTimeInterval(Self.retryAfter)
        case nil: break
        }
    }
}
#endif
