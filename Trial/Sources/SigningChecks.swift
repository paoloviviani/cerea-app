import AVFoundation
import CereaCore
import Foundation
import LocalAuthentication
import Security
import UserNotifications

/// Part 2: what survives a second build of the same app.
enum SigningChecks {
    // MARK: Code identity

    private static func codesign(_ arguments: [String]) -> RunResult {
        Command.run(executable: "/usr/bin/codesign", arguments: arguments, environment: [:], timeout: 60)
    }

    private static func requirement(_ app: String) -> String? {
        codesign(["-d", "-r-", app]).output.split(separator: "\n").first { $0.contains("designated =>") }
            .map { String($0.drop(while: { $0 != "=" }).dropFirst(2)).trimmingCharacters(in: .whitespaces) }
    }

    private static func codeHash(_ app: String) -> String? {
        codesign(["-d", "-vvv", app]).output.split(separator: "\n").first { $0.hasPrefix("CDHash=") }.map { String($0.dropFirst(7)) }
    }

    static func compare(family: String, first: String, second: String, writer: ReportWriter) {
        let name = TrialSystem.familyTitle(family)
        for (build, app) in [("1", first), ("2", second)] {
            let r = codesign(["--verify", "--strict", "--verbose=2", app])
            writer.record(.init("signing.\(family).verify\(build)", .signing, "Build \(build), \(name): the signature verifies",
                                r.code == 0 ? .pass : .fail, detail: r.code == 0 ? "" : r.failureReason))
        }
        let (a, b) = (codeHash(first), codeHash(second))
        writer.record(.init("signing.\(family).hashes", .signing, "The two \(name) builds have different code hashes",
                            a != nil && b != nil && a != b ? .pass : .fail, detail: "\(a ?? "none") and \(b ?? "none")"))
        let (x, y) = (requirement(first), requirement(second))
        writer.record(.init("signing.\(family).requirement", .signing, "The designated requirement survives build 2 (\(name))",
                            x != nil && x == y ? .pass : .fail, gating: false,
                            detail: "build 1: \(x ?? "none"); build 2: \(y ?? "none")"))
    }

    // MARK: Keychain

    private static let service = "org.cerea.trial.probe"

    private static func query(_ family: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: family]
    }

    /// Makes every would-be keychain dialog an error. An app with no Team ID gets the file-based
    /// login keychain (TN3137, https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains).
    /// The `LAContext` and `kSecUseAuthenticationUI` settings are what the data-protection keychain
    /// understands; for the file-based one `SecKeychainSetUserInteractionAllowed(false)` is the call
    /// that should suppress its dialog. That was not tried on a Mac: a 20 s watchdog covers it.
    private static func forbidPrompts(_ q: inout [CFString: Any]) {
        _ = SecKeychainSetUserInteractionAllowed(false)
        let context = LAContext()
        context.interactionNotAllowed = true
        q[kSecUseAuthenticationContext] = context
        q[kSecUseAuthenticationUI] = kSecUseAuthenticationUIFail
    }

    private static func explain(_ status: OSStatus) -> String {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
        return "status \(status): \(text)"
    }

    static func keychain(action: String, family: String, writer: ReportWriter) {
        let name = TrialSystem.familyTitle(family)
        let build = TrialSystem.binaryBuild
        // Should a dialog appear after all, this ends the wait.
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
            writer.record(.init("signing.\(family).keychain\(build)", .signing,
                                "Build \(build) reads the keychain item without asking (\(name))", .fail, gating: build == "1",
                                detail: "no answer after 20 s: a dialog was probably waiting"))
            _exit(0)
        }
        var q = query(family)
        forbidPrompts(&q)
        switch action {
        case "write":
            SecItemDelete(q as CFDictionary)
            var add = query(family)
            add[kSecValueData] = Data("trial".utf8)
            let status = SecItemAdd(add as CFDictionary, nil)
            writer.record(.init("signing.\(family).keychainWrite", .signing, "Build \(build) stores a keychain item (\(name))",
                                status == errSecSuccess ? .pass : .fail, detail: status == errSecSuccess ? "" : explain(status)))
        case "read":
            q[kSecReturnData] = true
            q[kSecMatchLimit] = kSecMatchLimitOne
            var out: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &out)
            let ok = status == errSecSuccess && (out as? Data) == Data("trial".utf8)
            // Build 1 reading its own item is the control for the measurement, so it counts.
            writer.record(.init("signing.\(family).keychain\(build)", .signing,
                                "Build \(build) reads the keychain item without asking (\(name))",
                                ok ? .pass : .fail, gating: build == "1", detail: ok ? "" : explain(status)))
        case "delete":
            let status = SecItemDelete(q as CFDictionary)
            print("delete: \(explain(status))")
        default:
            print("unknown keychain action")
        }
    }

    // MARK: Permissions (by hand: they need the app opened from the Finder or `open`)

    /// Build 1 asks; build 2 only looks. macOS attributes these to the app, so this is run from its
    /// window, not from a terminal.
    static func permissions(ask: Bool, writer: ReportWriter) async {
        let family = TrialSystem.signingFamily
        let build = TrialSystem.binaryBuild
        let name = TrialSystem.familyTitle(family)
        func record(_ what: String, _ title: String, _ ok: Bool, _ detail: String, numbers: [String: Double] = [:]) {
            writer.record(.init("permission.\(family).\(what).\(build)", .signing, "Build \(build): \(title) (\(name))",
                                ok ? .pass : .fail, gating: false, numbers: numbers, detail: detail))
        }

        // Documents: there is no call that says whether it is granted, so it is used, and timed.
        let file = TrialPaths.documents + "/permission-\(family).txt"
        let start = Date()
        var problem = ""
        do {
            if ask {
                try FileManager.default.createDirectory(atPath: TrialPaths.documents, withIntermediateDirectories: true)
                try Data("made by CereaTrial\n".utf8).write(to: URL(fileURLWithPath: TrialPaths.documents + "/.cerea-trial"))
                try Data("written by build \(build)\n".utf8).write(to: URL(fileURLWithPath: file))
            } else {
                _ = try Data(contentsOf: URL(fileURLWithPath: file))
            }
        } catch { problem = error.localizedDescription }
        record("documents", ask ? "writes in the Documents folder" : "reads the Documents folder again", problem.isEmpty, problem,
               numbers: ["seconds": Date().timeIntervalSince(start)])

        if ask { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        let microphoneText: String
        switch microphone {
        case .authorized: microphoneText = "allowed"
        case .notDetermined: microphoneText = "not asked yet"
        case .denied: microphoneText = "refused"
        case .restricted: microphoneText = "restricted"
        @unknown default: microphoneText = "unknown"
        }
        record("microphone", ask ? "is allowed to use the microphone" : "is still allowed the microphone, without asking",
               microphone == .authorized, microphoneText)

        let center = UNUserNotificationCenter.current()
        var requestProblem = ""
        if ask {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) } catch { requestProblem = error.localizedDescription }
        }
        let settings = await center.notificationSettings()
        let notificationText: String
        switch settings.authorizationStatus {
        case .authorized: notificationText = "allowed"
        case .notDetermined: notificationText = "not asked yet"
        case .denied: notificationText = "refused"
        case .provisional: notificationText = "provisional"
        default: notificationText = "other"
        }
        record("notifications", ask ? "may send notifications" : "may still send notifications, without asking",
               settings.authorizationStatus == .authorized,
               requestProblem.isEmpty ? notificationText : "\(notificationText); \(requestProblem)")
    }
}
