import CereaCore
import Foundation

/// The unattended checks and the small commands the scripts use.
///
///     CereaTrial --auto <report dir>
///     CereaTrial --part <name> <report dir>
///     CereaTrial --signing-compare <adhoc|cert> <app v1> <app v2> <report dir>
///     CereaTrial --keychain <write|read|delete> <adhoc|cert> <report dir>
///     CereaTrial --note <report dir> <id> <part> <pass|fail|notrun> <title> [detail]
///     CereaTrial --print <report dir>
enum CommandLineTool {
    static let parts: [(name: String, part: TrialReport.Part, timeout: TimeInterval)] = [
        ("galopin", .galopin, 600),
        ("chat-swiftui", .chat, 240),
        ("chat-textkit", .chat, 240),
        ("sealed", .sealed, 600),
    ]

    @MainActor
    static func run(_ arguments: [String]) -> Int32 {
        let command = arguments[0]
        let rest = Array(arguments.dropFirst())
        switch command {
        case "--auto" where rest.count == 1:
            return auto(rest[0])
        case "--part" where rest.count == 2:
            return part(rest[0], ReportWriter(directory: rest[1]))
        case "--signing-compare" where rest.count == 4:
            SigningChecks.compare(family: rest[0], first: rest[1], second: rest[2], writer: ReportWriter(directory: rest[3]))
            return 0
        case "--keychain" where rest.count == 3:
            SigningChecks.keychain(action: rest[0], family: rest[1], writer: ReportWriter(directory: rest[2]))
            return 0
        case "--note" where rest.count >= 5:
            guard let part = TrialReport.Part(rawValue: rest[2]) else { return 2 }
            let status: TrialReport.Status = rest[3] == "pass" ? .pass : rest[3] == "fail" ? .fail : .notRun
            ReportWriter(directory: rest[0]).record(.init(rest[1], part, rest[4], status, gating: false,
                                                          detail: rest.count > 5 ? rest[5] : "by hand"))
            return 0
        case "--print" where rest.count == 1:
            print(TrialReport.load(from: rest[0]).markdown(short: true))
            return 0
        default:
            print("usage: CereaTrial --auto <report dir>")
            return 2
        }
    }

    /// Each part runs in its own process: a crash or a hang loses that part only, and memory
    /// numbers start from nothing.
    static func runPart(_ name: String, into writer: ReportWriter, onLine: @escaping @Sendable (String) -> Void = { print($0) }) {
        guard let entry = parts.first(where: { $0.name == name }), let executable = Bundle.main.executablePath else { return }
        let scratch = writer.directory + "/parts/" + name
        try? FileManager.default.removeItem(atPath: scratch)
        let result = Command.run(executable: executable, arguments: ["--part", name, scratch],
                                 environment: ProcessInfo.processInfo.environment, timeout: entry.timeout, onLine: onLine)
        for check in TrialReport.load(from: scratch).checks { writer.record(check) }
        let finished = result.code == 0 && !result.timedOut
        writer.record(.init("\(name).completed", entry.part, "\(name): the checks ran to the end", finished ? .pass : .fail,
                            detail: finished ? "" : (result.timedOut ? "stopped after \(Int(entry.timeout)) s" : "ended early: \(result.failureReason)")))
        try? FileManager.default.removeItem(atPath: scratch)
    }

    private static func auto(_ directory: String) -> Int32 {
        let writer = ReportWriter(directory: directory)
        for entry in parts { runPart(entry.name, into: writer) }
        let report = TrialReport.load(from: directory)
        print(report.markdown(short: true))
        return report.failed.isEmpty ? 0 : 1
    }

    @MainActor
    private static func part(_ name: String, _ writer: ReportWriter) -> Int32 {
        switch name {
        case "galopin":
            GalopinChecks.run(writer: writer)
            return 0
        case "chat-swiftui", "chat-textkit":
            return CommandDelegate.run {
                await ChatMeasurement.run(renderer: name == "chat-textkit" ? .textKit : .swiftUI, writer: writer)
                return 0
            }
        case "sealed":
            return CommandDelegate.run {
                await SealedChecks(writer: writer).run()
                return 0
            }
        default:
            return 2
        }
    }
}
