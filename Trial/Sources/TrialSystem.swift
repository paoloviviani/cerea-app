import CereaCore
import Foundation

enum TrialPaths {
    static var support: String { NSHomeDirectory() + "/Library/Application Support/CereaTrial" }
    static var report: String { support + "/report" }
    static var documents: String { NSHomeDirectory() + "/Documents/CereaTrial" }
    static var connectorFolder: String { NSTemporaryDirectory() + "CereaTrial-files" }
    static var bundledGalopin: String { Bundle.main.bundlePath + "/Contents/Helpers/galopin" }
    static var bundledNode: String { (Bundle.main.resourcePath ?? "") + "/node" }
    static var vendorWeb: String { (Bundle.main.resourcePath ?? "") + "/web" }
}

enum TrialSystem {
    #if TRIAL_V2
    static let binaryBuild = "2"
    #else
    static let binaryBuild = "1"
    #endif

    /// Which signature this copy carries: the ad hoc one gets its own bundle id, so that the two
    /// do not share permissions.
    static var signingFamily: String {
        (Bundle.main.bundleIdentifier ?? "").hasSuffix(".adhoc") ? "adhoc" : "cert"
    }

    static func familyTitle(_ family: String) -> String {
        family == "adhoc" ? "ad hoc signature" : "self-made certificate"
    }

    private static func sysctlText(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "unknown" }
        return String(cString: buffer)
    }

    static var isVirtualMachine: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.hv_vmm_present", &value, &size, nil, 0) == 0 && value == 1
    }

    static var info: [String: String] {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        return [
            "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
            "model": sysctlText("hw.model"),
            "architecture": architecture,
            "virtual machine": isVirtualMachine ? "yes" : "no",
            "trial build": (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? binaryBuild,
            "signed with": familyTitle(signingFamily),
        ]
    }

    private static let hiddenLock = NSLock()
    private static var hidden: [String] = []

    /// Server and identity-provider addresses seen in this run: their hosts are taken out of
    /// everything written from now on. Those of the pairing are read from its file.
    static func hide(_ addresses: [String?]) {
        hiddenLock.lock(); hidden += addresses.compactMap { $0 }; hiddenLock.unlock()
    }

    static var redactor: Redactor {
        var words = [NSUserName(), NSFullUserName()]
        words += NSFullUserName().split(separator: " ").map(String.init)
        let host = ProcessInfo.processInfo.hostName
        words += [host, String(host.prefix(while: { $0 != "." }))]
        if let computer = Host.current().localizedName { words.append(computer) }
        // "runner" is the user on CI machines and an ordinary word.
        hiddenLock.lock(); let seen = hidden; hiddenLock.unlock()
        let paired = Pairing.Credentials.addresses(GalopinHome(support: TrialPaths.support).credentialsFile)
        return Redactor(home: NSHomeDirectory(), words: words.filter { $0 != "runner" } + Redactor.hosts(in: seen + paired))
    }
}

/// Writes checks into a report directory. Loads before each write: the app and its helper
/// processes share the file.
final class ReportWriter: @unchecked Sendable {
    let directory: String
    private let lock = NSLock()

    init(directory: String) { self.directory = directory }

    func record(_ check: TrialReport.Check) {
        lock.lock(); defer { lock.unlock() }
        var report = TrialReport.load(from: directory)
        report.system.merge(TrialSystem.info) { _, new in new }
        report.record(check)
        do { try report.save(to: directory, redactor: TrialSystem.redactor) } catch { print("cannot write the report: \(error)") }
        print("[\(check.status.rawValue)] \(check.id): \(TrialSystem.redactor.redact(check.title))")
        fflush(stdout)
    }
}
