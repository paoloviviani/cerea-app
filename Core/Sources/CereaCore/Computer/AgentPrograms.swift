#if os(macOS) || os(Linux)
import Foundation

/// A user's own install of a coding agent, found as galopin finds it (agent/discover.go), so that
/// the app and `enroll --engine auto` agree.
struct AgentPrograms: Sendable {
    /// galopin's PATH, then the folders installers use.
    var path: [String]
    var installers: [String]
    /// What a program that is asked runs with.
    var environment: [String: String]

    static let order = ["opencode", "vibe", "goose"]

    static func program(_ engine: String) -> String { engine == "vibe" ? "vibe-acp" : engine }

    /// galopin is told to run another copy of goose or Vibe.
    func overridden(_ engine: String) -> Bool {
        let name = engine == "goose" ? "GALOPIN_GOOSE_BIN" : engine == "vibe" ? "GALOPIN_VIBE_BIN" : ""
        return environment[name]?.isEmpty == false
    }

    /// The first program of its name on PATH, then those in the installers' folders.
    func candidates(_ engine: String) -> [String] {
        let name = Self.program(engine)
        var out = ProgramSearch.find(name, in: path).map { [$0] } ?? []
        for file in installers.map({ $0 + "/" + name })
        where FileManager.default.isExecutableFile(atPath: file) && !out.contains(file) { out.append(file) }
        return out
    }

    /// Whether `program` is that agent and not another of its name (pressly/goose is also "goose").
    /// It runs with homes of its own to write in. Blocks.
    static func isAgent(_ engine: String, program: String, environment: [String: String]) -> Bool {
        let arguments = engine == "goose" ? ["acp", "--help"] : ["--help"]
        let says = engine == "goose" ? "acp agent" : engine == "vibe" ? "mistral vibe" : "opencode"
        let home = NSTemporaryDirectory() + "cerea-probe-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        var environment = environment
        environment["VIBE_HOME"] = home
        environment["GOOSE_PATH_ROOT"] = home
        let said = Command.run(executable: program, arguments: arguments, environment: environment, timeout: 60)
        return said.code == 0 && said.output.lowercased().contains(says)
    }

    /// The user's own copy, asked now. Blocks.
    func own(_ engine: String) -> String? {
        candidates(engine).first { Self.isAgent(engine, program: $0, environment: environment) }
    }
}
#endif
