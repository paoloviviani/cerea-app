#if os(macOS) || os(Linux)
import Foundation

/// The app's galopin: the stable copy, its own directory, one-shot commands, enrolment and the
/// supervised `run`. Every command gets `--creds` of the app's own directory.
public final class GalopinClient: @unchecked Sendable {
    public let executable: String
    public let home: GalopinHome
    public let environment: [String: String]
    private let onLine: @Sendable (String) -> Void
    private let lock = NSLock()
    private var supervisor: GalopinSupervisor?
    private var commands: [ChildProcess] = []
    private var stopped = false

    public init(executable: String, home: GalopinHome, environment: [String: String],
                onLine: @escaping @Sendable (String) -> Void = { _ in }) {
        self.executable = executable; self.home = home; self.environment = environment; self.onLine = onLine
    }

    /// Runs a command to the end, streaming its lines. Blocks: call it off the main thread.
    @discardableResult
    public func exec(_ args: [String], timeout: TimeInterval, extraEnvironment: [String: String] = [:],
                     onLine extra: @escaping @Sendable (String) -> Void = { _ in }) -> RunResult {
        let full = GalopinArguments.withCredentials(args, home.credentialsFile)
        onLine("$ galopin " + args.joined(separator: " "))
        let env = environment.merging(extraEnvironment) { _, new in new }
        var child: ChildProcess?
        let log = onLine
        let result = Command.run(executable: executable, arguments: full, environment: env, timeout: timeout,
                                 onStart: { c in child = c; self.track(c) },
                                 onLine: { log($0); extra($0) })
        lock.lock(); commands.removeAll { $0 === child }; lock.unlock()
        return result
    }

    private func track(_ child: ChildProcess) {
        lock.lock(); commands.append(child); lock.unlock()
    }

    public func version() -> String? {
        let r = exec(["version"], timeout: 30)
        return r.code == 0 ? r.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    public func pairing(with server: Pairing.Server) -> Pairing {
        Pairing.check(credentialsFile: home.credentialsFile, server: server)
    }

    /// Starts the MCP server of one mcp.json entry, lists its tools and stops it. Needs no server.
    public func testConnector(_ name: String = ConnectorsFile.name, timeout: TimeInterval = 240) -> RunResult {
        exec(["connectors", "test", name], timeout: timeout)
    }

    public enum EnrollResult: Equatable, Sendable {
        case ok
        case failed(String)
    }

    /// Enrols connectors-only, or as a coding-agent computer after installing the engine it names
    /// (when that fails nothing is enrolled). The sign-in page is not opened by galopin: `openSignIn`
    /// gets its address, only when it is on the server's identity provider.
    public func enroll(server: Pairing.Server, options: GalopinArguments.PairOptions, userHome: String,
                       replace: Bool = false, timeout: TimeInterval = 600,
                       openSignIn: @escaping @Sendable (URL) -> Void) -> EnrollResult {
        // Enrolling under a running galopin is refused by its instance lock.
        stopRun()
        if options.agent, let engine = options.engine, GalopinArguments.ownEngines.contains(engine) {
            let r = exec(GalopinArguments.engineInstall(engine), timeout: 1800)
            if r.code != 0 { return .failed("\(engine) could not be installed: \(r.failureReason)") }
        }
        var opts = options
        opts.flow = .loopback
        let provider = server.identityProvider
        let log = onLine
        let r = exec(GalopinArguments.enroll(address: server.address, options: opts, replace: replace, home: userHome),
                     timeout: timeout, extraEnvironment: ["GALOPIN_NO_BROWSER": "1"]) { line in
            guard line.hasPrefix("authorize-url: ") else { return }
            if let url = ServerProbe.signInURL(line: line, identityProvider: provider) {
                openSignIn(url)
            } else {
                log("The sign-in address is not on this server's sign-in provider: not opened.")
            }
        }
        return r.code == 0 ? .ok : .failed(r.failureReason)
    }

    /// The goose or Vibe this pairing runs; nil for opencode, connectors only or no pairing.
    public var pairedEngine: String? {
        guard let c = Pairing.Credentials.read(home.credentialsFile), c.mode != "connectors", let engine = c.engine,
              GalopinArguments.ownEngines.contains(engine) else { return nil }
        return engine
    }

    /// Keeps `galopin run` going. A goose or Vibe pairing has its engine checked first (an app
    /// update can pin a newer one). Refuses another server's pairing. Blocks while installing.
    public func startRun(server: Pairing.Server? = nil, timing: GalopinSupervisor.Timing = .init(),
                         onState: @escaping @Sendable (GalopinSupervisor.State) -> Void = { _ in }) {
        if let server, case .other(let address) = pairing(with: server) {
            onLine("Not starting galopin: this computer is paired with \(address), not this server.")
            return
        }
        lock.lock(); stopped = false; let existing = supervisor; lock.unlock()
        if let existing { existing.start(); return }
        if let engine = pairedEngine {
            // A failure (offline, say) starts galopin all the same: an older copy still works.
            let r = exec(GalopinArguments.engineInstall(engine), timeout: 1800)
            if r.code != 0 { onLine("\(engine) could not be installed: \(r.failureReason)") }
        }
        let next = GalopinSupervisor(executable: executable,
                                     arguments: GalopinArguments.withCredentials(["run"], home.credentialsFile),
                                     environment: environment, timing: timing, onLine: onLine, onState: onState)
        lock.lock()
        // Stopped while the engine was being installed.
        if stopped { lock.unlock(); return }
        supervisor = next
        lock.unlock()
        next.start()
    }

    public var run: GalopinSupervisor? { lock.lock(); defer { lock.unlock() }; return supervisor }

    public func stopRun() {
        lock.lock(); stopped = true; let s = supervisor; supervisor = nil; lock.unlock()
        s?.stop()
    }

    /// For quit: ends the commands under way and the supervised run, and waits for them.
    public func shutdown() {
        lock.lock(); let running = commands; lock.unlock()
        running.forEach { $0.stop(grace: 3) }
        stopRun()
    }

    /// Other `galopin run`/`serve` processes of this user (the Electron app's, a terminal's). Their
    /// pairings are their own; this app only reports them.
    public func otherGalopins() -> [ProcessScan.Row] {
        let env = environment.merging(["LC_ALL": "C", "LANG": "C"]) { _, new in new }
        let r = Command.run(executable: "/bin/ps", arguments: ProcessScan.psArguments, environment: env, timeout: 5)
        guard r.code == 0 else { return [] }
        let own = run?.pid.map { [$0] } ?? []
        return ProcessScan.otherGalopins(ProcessScan.parse(r.output), excluding: own, uid: getuid())
    }
}
#endif
