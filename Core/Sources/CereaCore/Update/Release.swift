import Foundation

// The releases of the Mac app: which is the latest, where its files are, and whether a copy of the
// app can take one (docs/packaging.md).

/// A release's version: digits.digits.digits, compared as numbers.
public struct ReleaseVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]) else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: ReleaseVersion, b: ReleaseVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

/// The processor of this Mac, which has its own zip.
public enum UpdateChip: String, Sendable {
    case appleSilicon = "apple-silicon"
    case intel

    /// From `sysctl hw.optional.arm64`: 1 on an Apple chip, also under Rosetta; not there on Intel.
    public init(arm64Flag: Int?) { self = arm64Flag == 1 ? .appleSilicon : .intel }
}

public enum UpdateSource {
    public static let repository = "paoloviviani/cerea-app"
    private static let releases = "https://github.com/\(repository)/releases"
    public static let latest = URL(string: releases + "/latest")!
    /// What installs and updates the app from Terminal.
    public static let installCommand = "curl -fsSL \(releases)/latest/download/install.sh | bash"

    public static func page(_ version: ReleaseVersion) -> URL {
        URL(string: "\(releases)/tag/v\(version)")!
    }

    public static func zip(_ version: ReleaseVersion, _ chip: UpdateChip) -> URL {
        URL(string: "\(releases)/download/v\(version)/Cerea-\(version)-\(chip.rawValue).zip")!
    }

    /// The version in the address `latest` redirects to. Nil for any other host, repository or form.
    public static func version(fromRedirect url: URL) -> ReleaseVersion? {
        let text = url.absoluteString
        let start = releases + "/tag/v"
        guard text.hasPrefix(start) else { return nil }
        return ReleaseVersion(String(text.dropFirst(start.count)))
    }
}

/// Why this copy of the app can't update itself.
public enum UpdateBlocker: Equatable, Sendable {
    /// macOS runs it from a temporary, read-only place.
    case translocated
    case folderNotWritable
    /// An ad hoc signature: no later build can be told to be the same app.
    case noCertificate

    public static func find(appPath: String, writable: Bool, requirement: String?) -> UpdateBlocker? {
        if appPath.contains("/AppTranslocation/") { return .translocated }
        if !writable { return .folderNotWritable }
        guard let requirement, namesCertificate(requirement) else { return .noCertificate }
        return nil
    }

    /// Whether a designated requirement, as text, ties the app to a certificate rather than to the
    /// hash of one build.
    public static func namesCertificate(_ requirement: String) -> Bool {
        // Without what is quoted: an identifier may contain any word.
        let words = requirement.split(separator: "\"", omittingEmptySubsequences: false).enumerated()
            .filter { $0.offset % 2 == 0 }.map { String($0.element) }.joined(separator: " ")
        if words.contains("cdhash") { return false }
        return words.contains("certificate") || words.contains("anchor")
    }
}

/// Why an unpacked download is not installed.
public enum UpdateRefusal: Equatable, Sendable {
    case signature
    case otherApp
    case wrongVersion
    case notNewer
    /// It needs a newer macOS: the version it asks for.
    case system(String)

    /// What the unpacked app's Info.plist says, against what was offered. The signature is checked apart.
    public static func check(bundleID: String?, version: String?, minimumSystem: String?, expectedID: String,
                             offered: ReleaseVersion, running: ReleaseVersion, system: [Int]) -> UpdateRefusal? {
        guard bundleID == expectedID else { return .otherApp }
        guard let version, ReleaseVersion(version) == offered else { return .wrongVersion }
        guard offered > running else { return .notNewer }
        if let minimumSystem, !meets(minimumSystem, system: system) { return .system(minimumSystem) }
        return nil
    }

    /// `minimum` as in LSMinimumSystemVersion ("14.0"), `system` as major, minor, patch.
    static func meets(_ minimum: String, system: [Int]) -> Bool {
        let parts = minimum.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, !parts.contains(nil) else { return false }
        let needed = parts.compactMap { $0 }
        for i in 0..<max(needed.count, system.count) {
            let a = i < system.count ? system[i] : 0, b = i < needed.count ? needed[i] : 0
            if a != b { return a > b }
        }
        return true
    }
}
