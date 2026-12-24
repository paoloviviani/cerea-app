#if os(macOS) || os(Linux)
import Foundation

/// Coding tools on this computer: one opened through Cerea in a terminal (`galopin launch`), or set
/// up so that typing its name goes through Cerea (`galopin setup --default`). Both use the pairing
/// with coding agents, whose model gateway they are billed by.
extension ComputerEngine {
    func readTools() {
        let credentials = connected.map { $0.directory + "/credentials.json" }
        coding.tools = ComputerCoding.toolIDs.map { id in
            // Only a command of this pairing counts as set up.
            let shim = (try? String(contentsOfFile: shimsDirectory + "/" + id, encoding: .utf8)) ?? ""
            return .init(id: id, name: ComputerCoding.name(id),
                         installed: findProgram(id) != nil || (GalopinArguments.ownEngines.contains(id) && ownCopy(id) != nil),
                         byDefault: credentials.map { shim.contains("--creds " + Self.quoted($0)) } ?? false)
        }
    }

    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public func launchTool(_ id: String, folder: String) {
        guard ComputerCoding.toolIDs.contains(id), codingAgents, let record = connected, let binaries else { return }
        problem = nil
        var isDirectory: ObjCBool = false
        guard folder.hasPrefix("/"), FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            problem = .tool("The folder is not there.")
            return changed()
        }
        let script = try? launchScript(id, folder: folder, record: record, node: binaries.node, galopin: binaries.galopin)
        if let script, env.openTerminal?(script) == true {
            // Said by the terminal that opened.
        } else {
            problem = .tool("Terminal couldn't be opened.")
        }
        changed()
    }

    /// A script a terminal runs once; it takes itself away first. No tokens: galopin reads them
    /// from its own file.
    private func launchScript(_ id: String, folder: String, record: ComputerChoices.Record, node: String,
                              galopin: String) throws -> URL {
        let directory = env.supportDirectory + "/launch"
        try StableCopy.ensurePrivateDirectory(directory)
        // Left by a terminal that never ran them.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? [] where name.hasSuffix(".command") {
            try? FileManager.default.removeItem(atPath: directory + "/" + name)
        }
        let path = directory + "/" + id + "-" + UUID().uuidString.prefix(8) + ".command"
        let script = """
        #!/bin/sh
        unlink \(Self.quoted(path))
        export CEREA_DESKTOP_APP=1
        export GALOPIN_INSTALL_DIR=\(Self.quoted(env.supportDirectory + "/shims"))
        export GALOPIN_NODE_DIR=\(Self.quoted(node))
        export PATH="$PATH":\(Self.quoted(node))
        cd \(Self.quoted(folder)) || exit 1
        exec \(Self.quoted(galopin)) launch \(id) --creds \(Self.quoted(record.directory + "/credentials.json"))

        """
        guard FileManager.default.createFile(atPath: path, contents: Data(script.utf8),
                                             attributes: [.posixPermissions: 0o700]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return URL(fileURLWithPath: path)
    }

    public func setToolDefault(_ id: String, _ on: Bool) {
        guard ComputerCoding.toolIDs.contains(id), connected != nil, codingAgents || !on else { return }
        problem = nil
        enqueue { [weak self] in await self?.setUp(id, on) }
    }

    private func setUp(_ id: String, _ on: Bool) async {
        let mine = epoch
        guard let record = connected, let client = client(for: record) else { return }
        let arguments = ["setup", id, on ? "--default" : "--remove"]
        let result = await offMain { client.exec(arguments, timeout: 60) }
        guard mine == epoch else { return }
        if result.code != 0 {
            problem = .tool(log.redact(result.failureReason))
        } else if on && !useOwnPairing(id, credentials: record.directory + "/credentials.json") {
            // Without it the command would use another pairing: not left in place.
            _ = await offMain { client.exec(["setup", id, "--remove"], timeout: 60) }
            guard mine == epoch else { return }
            problem = .tool("The command could not be written.")
        }
        readTools()
    }

    /// galopin writes the commands for its own default folder; this app's pairing is elsewhere.
    private func useOwnPairing(_ id: String, credentials: String) -> Bool {
        let files = [env.supportDirectory + "/shims/" + id + "-galopin", shimsDirectory + "/" + id]
        for file in files {
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return false }
            let plain = "' launch \(id) -- "
            guard text.contains(plain) else { return false }
            let ours = text.replacingOccurrences(of: plain, with: "' launch \(id) --creds \(Self.quoted(credentials)) -- ")
            // In place: the file keeps its permissions.
            guard (try? ours.write(toFile: file, atomically: false, encoding: .utf8)) != nil else { return false }
        }
        return true
    }

    /// The commands set up for this pairing go when it can no longer serve them.
    func removeToolDefaults() async {
        readTools()
        let set = coding.tools.filter(\.byDefault).map(\.id)
        guard !set.isEmpty, let record = connected, let client = client(for: record) else { return }
        _ = await offMain { set.map { client.exec(["setup", $0, "--remove"], timeout: 60) } }
        readTools()
    }
}
#endif
