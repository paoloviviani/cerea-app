import CereaCore
import Foundation

/// Part 1, the unattended half: everything galopin does that needs no Cerea server.
enum GalopinChecks {
    static func makeClient(support: String, writer: ReportWriter?, onLine: @escaping @Sendable (String) -> Void) throws -> (GalopinClient, StableCopy.Node?) {
        let home = GalopinHome(support: support)
        let environment = ProcessInfo.processInfo.environment
        try home.prepare(home: NSHomeDirectory(), environment: environment, isMac: true)
        let copy = try StableCopy.ensureGalopin(bundled: TrialPaths.bundledGalopin, supportDirectory: support)
        var node: StableCopy.Node?
        do { node = try StableCopy.ensureNode(bundled: TrialPaths.bundledNode, supportDirectory: support) } catch { onLine("\(error)") }
        let env = home.environment(base: environment, nodeBinDirectory: node?.binDirectory)
        return (GalopinClient(executable: copy, home: home, environment: env, onLine: onLine), node)
    }

    private static func wait(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if condition() { return true }; Thread.sleep(forTimeInterval: 0.05) }
        return condition()
    }

    private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String] = []
        func add(_ line: String) { lock.lock(); all.append(line); lock.unlock(); print(line) }
        var tail: String { lock.lock(); defer { lock.unlock() }; return all.suffix(6).joined(separator: " / ") }
    }

    static func run(writer: ReportWriter) {
        func record(_ id: String, _ title: String, _ ok: Bool, numbers: [String: Double] = [:], detail: String = "") {
            writer.record(.init("galopin.\(id)", .galopin, title, ok ? .pass : .fail, numbers: numbers, detail: detail))
        }
        guard FileManager.default.fileExists(atPath: TrialPaths.bundledGalopin) else {
            writer.record(.init("galopin.bundled", .galopin, "galopin is built into the app", .notRun, detail: "this build has none"))
            return
        }
        // Its own directory, so a pairing made by hand in the app is not touched.
        let support = TrialPaths.support + "/unattended"
        try? FileManager.default.removeItem(atPath: support)
        defer { try? FileManager.default.removeItem(atPath: support) }

        let lines = Lines()
        let client: GalopinClient
        let node: StableCopy.Node?
        do {
            (client, node) = try makeClient(support: support, writer: writer) { lines.add($0) }
        } catch {
            record("copy", "A private, hash-checked copy of galopin is made", false, detail: "\(error)")
            return
        }
        defer { client.shutdown() }

        let version = client.version()
        record("version", "The unnotarised app starts galopin --version", version != nil, detail: version.map { "galopin \($0)" } ?? lines.tail)

        do {
            let mode = (try FileManager.default.attributesOfItem(atPath: client.executable)[.posixPermissions] as? NSNumber)?.intValue
            try Data("changed".utf8).write(to: URL(fileURLWithPath: client.executable))
            _ = try StableCopy.ensureGalopin(bundled: TrialPaths.bundledGalopin, supportDirectory: support)
            let same = try Digest256.hex(ofFile: client.executable) == Digest256.hex(ofFile: TrialPaths.bundledGalopin)
            record("copy", "A private, hash-checked copy of galopin is made, and remade when changed", mode == 0o700 && same && client.version() != nil)
        } catch {
            record("copy", "A private, hash-checked copy of galopin is made", false, detail: "\(error)")
        }

        if let node {
            let r = Command.run(executable: node.binDirectory + "/node", arguments: ["--version"], environment: client.environment, timeout: 60)
            record("node", "The app's own Node is copied out and runs", r.code == 0, detail: r.output)
        } else {
            writer.record(.init("galopin.node", .galopin, "The app's own Node is copied out and runs", .notRun, detail: "no Node in this build"))
        }

        // Three quick failures (no pairing at all) stop the restarts.
        let quick = GalopinSupervisor.Timing(quickExit: 4, retryBase: 0.2)
        client.startRun(timing: quick)
        let gaveUp = wait(30) { client.run?.state == .gaveUp }
        record("strikes", "galopin failing at once three times is not restarted again", gaveUp && client.run?.starts == 3,
               numbers: ["starts": Double(client.run?.starts ?? 0)])
        client.stopRun()

        // A pairing with a server that is not there: run stays up and retries.
        let fake = #"{"issuer":"http://127.0.0.1:1/i","token_endpoint":"http://127.0.0.1:1/t","client_id":"t","refresh_token":"r","access_token":"a","expires_in":3600,"obtained_at_unix":1,"cerea_origin":"http://127.0.0.1:1","mode":"connectors"}"#
        do { try Data(fake.utf8).write(to: URL(fileURLWithPath: client.home.credentialsFile)) } catch {
            record("run", "galopin run stays up", false, detail: "\(error)")
            return
        }
        client.startRun(timing: .init(quickExit: 1, retryBase: 0.2))
        guard let supervisor = client.run, wait(10, { supervisor.pid != nil }) else {
            record("run", "galopin run stays up", false, detail: lines.tail)
            return
        }
        Thread.sleep(forTimeInterval: 3)
        let first = supervisor.pid
        record("run", "galopin run stays up", first != nil && supervisor.starts == 1, detail: first == nil ? lines.tail : "")

        let second = GalopinSupervisor(executable: client.executable,
                                       arguments: GalopinArguments.withCredentials(["run"], client.home.credentialsFile),
                                       environment: client.environment, timing: .init(quickExit: 30, retryBase: 0.2, maxStrikes: 1))
        second.start()
        _ = wait(20) { second.state == .gaveUp }
        record("lock", "A second galopin on the same pairing is refused, and the holder is named", second.lockHolder == first && first != nil)
        second.stop()

        if let first {
            let start = Date()
            kill(first, SIGKILL)
            let back = wait(20) { supervisor.pid != nil && supervisor.pid != first }
            record("restart", "galopin is restarted after a crash", back, numbers: ["seconds": Date().timeIntervalSince(start)])
            Thread.sleep(forTimeInterval: 2)
        }
        let last = supervisor.pid
        let start = Date()
        client.stopRun()
        record("stop", "Stop ends galopin", last != nil && wait(10) { kill(last!, 0) != 0 },
               numbers: ["seconds": Date().timeIntervalSince(start)])

        // The npx connector, started by galopin itself, with no server.
        if node != nil {
            do {
                try? FileManager.default.removeItem(atPath: client.home.credentialsFile)
                try FileManager.default.createDirectory(atPath: TrialPaths.connectorFolder, withIntermediateDirectories: true)
                try ConnectorsFile.write(to: client.home.mcpFile, folder: TrialPaths.connectorFolder)
                let began = Date()
                let r = client.testConnector()
                let tools = ConnectorsFile.toolCount(output: r.output) ?? 0
                record("npx", "galopin starts an npx connector and lists its tools", r.code == 0 && tools > 0,
                       numbers: ["tools": Double(tools), "seconds": Date().timeIntervalSince(began)],
                       detail: r.code == 0 ? ConnectorsFile.package : lines.tail)
            } catch {
                record("npx", "galopin starts an npx connector and lists its tools", false, detail: "\(error)")
            }
        } else {
            writer.record(.init("galopin.npx", .galopin, "galopin starts an npx connector", .notRun, detail: "no Node in this build"))
        }
        writer.record(.init("galopin.others", .galopin, "Other galopin copies of this user are found", .pass, gating: false,
                            numbers: ["running": Double(client.otherGalopins().count)]))
    }
}
