#if os(macOS) || os(Linux)
import Foundation

/// A computer of the account, with what the server says about its coding agents.
struct ComputerAgentRow: Decodable, Sendable {
    struct Agents: Decodable, Sendable {
        var used: Bool?
        var switchable: Bool?
    }

    var id: String
    var machineId: String?
    var online: Bool?
    var pending: Bool?
    @Soft var agents: Agents?
}

extension CereaClient {
    func ownComputers(cursor: String?) async throws -> Page<ComputerAgentRow> {
        try await page(["computers"], cursor: cursor, limit: 100)
    }
}

/// Finding programs, as galopin does.
enum ProgramSearch {
    /// PATH, then the places a Finder-opened app does not have on it.
    static func directories(path: String?, more: [String], without: [String] = []) -> [String] {
        let listed = (path ?? "").split(separator: ":").map(String.init)
        var seen = Set(without)
        return (listed + more).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func find(_ name: String, in directories: [String]) -> String? {
        directories.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// What galopin's own files say was chosen before, and the changes its flags can't make.
enum AgentPolicy {
    static func file(_ directory: String) -> String { directory + "/policy.json" }

    private static func object(_ path: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The form's starting values for this pairing. "Any folder" is never one of them.
    static func options(directory: String, fallbackEngine: String) -> ComputerCoding.Options {
        var out = ComputerCoding.Options()
        out.engine = fallbackEngine
        if let credentials = object(directory + "/credentials.json"), credentials["mode"] as? String != "connectors" {
            if let engine = credentials["engine"] as? String, ComputerCoding.engineIDs.contains(engine) {
                out.engine = engine
            } else {
                out.engine = "opencode"
            }
            if credentials["bill_to_default"] as? Bool != true, let group = credentials["group"] as? String, !group.isEmpty {
                out.billing = .group(group)
            }
        }
        guard let policy = object(file(directory)) else { return out }
        out.terminals = policy["terminal"] as? String == "allowed"
        out.files = policy["files"] as? String != "off"
        out.saveFiles = policy["fileWrite"] as? String == "allowed"
        out.projectConfig = policy["projectConfig"] as? String == "allowed"
        out.folders = policy["workspaceRoots"] as? [String] ?? []
        return out
    }

    /// galopin keeps what a policy already forbids, and the folders when none are named. Where the
    /// user now chose otherwise on screen, those entries are written; everything else is left.
    static func align(directory: String, with options: ComputerCoding.Options) throws {
        let path = file(directory)
        guard FileManager.default.fileExists(atPath: path) else { return }
        guard var policy = object(path) else { throw CocoaError(.fileReadCorruptFile) }
        policy["files"] = options.files ? "read" : "off"
        policy["projectConfig"] = options.projectConfig ? "allowed" : "denied"
        if options.anyFolder { policy["workspaceRoots"] = [String]() }
        let data = try JSONSerialization.data(withJSONObject: policy, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }
}

/// The pairing as it was before it was made again, so that a cancel, a quit or a failure leaves
/// the connection that worked. The copies hold the sign-in: private, and removed afterwards.
enum PairingBackup {
    static let names = ["credentials.json", "machine-id", "policy.json"]

    static func folder(_ directory: String) -> String { directory + "/before-switch" }

    static func exists(_ directory: String) -> Bool {
        FileManager.default.fileExists(atPath: folder(directory) + "/credentials.json")
    }

    static let shares = "files.json"

    static func holdsShares(_ directory: String) -> Bool {
        FileManager.default.fileExists(atPath: folder(directory) + "/" + shares)
    }

    /// Takes the shared folders out of the pairing until `returnShares`.
    static func holdShares(_ directory: String) throws {
        let file = directory + "/" + shares
        guard FileManager.default.fileExists(atPath: file) else { return }
        try copy(file, to: folder(directory) + "/" + shares)
        try FileManager.default.removeItem(atPath: file)
    }

    /// The same for a connection made anew, which has no copy of the pairing yet.
    static func holdSharesForPairing(_ directory: String) throws {
        guard FileManager.default.fileExists(atPath: directory + "/" + shares) else { return }
        try StableCopy.ensurePrivateDirectory(folder(directory))
        try holdShares(directory)
    }

    /// Puts them back and keeps no copy, which could later be put over newer ones.
    static func releaseShares(_ directory: String) throws {
        try returnShares(directory)
        try? FileManager.default.removeItem(atPath: folder(directory) + "/" + shares)
    }

    /// Puts them back, if they are held.
    static func returnShares(_ directory: String) throws {
        try restore(shares, in: directory)
    }

    static func save(_ directory: String) throws {
        let target = folder(directory)
        // Folders still held from before are not thrown away with the old copy.
        if !FileManager.default.fileExists(atPath: directory + "/" + shares) { try returnShares(directory) }
        try? FileManager.default.removeItem(atPath: target)
        try StableCopy.ensurePrivateDirectory(target)
        for name in names where FileManager.default.fileExists(atPath: directory + "/" + name) {
            try copy(directory + "/" + name, to: target + "/" + name)
        }
    }

    private static func copy(_ source: String, to target: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: source))
        let temporary = target + "." + UUID().uuidString
        guard FileManager.default.createFile(atPath: temporary, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(temporary, target) == 0 else {
            try? FileManager.default.removeItem(atPath: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Puts one file back as it was.
    static func restore(_ name: String, in directory: String) throws {
        let saved = folder(directory) + "/" + name
        if FileManager.default.fileExists(atPath: saved) {
            try copy(saved, to: directory + "/" + name)
        }
    }

    /// Everything as it was; a policy there was none of is removed.
    static func restore(_ directory: String) throws {
        guard exists(directory) else { return }
        for name in names { try restore(name, in: directory) }
        try returnShares(directory)
        if !FileManager.default.fileExists(atPath: folder(directory) + "/policy.json") {
            try? FileManager.default.removeItem(atPath: AgentPolicy.file(directory))
        }
        discard(directory)
    }

    static func discard(_ directory: String) {
        try? FileManager.default.removeItem(atPath: folder(directory))
    }
}
#endif
