import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The folder an update is put together in, beside the app and so on its volume, and the swap of the
/// old app for the new one. scripts/install.sh uses the same folders and names.
public enum UpdateStaging {
    public static let prefix = ".cerea-update."
    /// The app that was replaced, or is being.
    public static let old = "old.app"
    /// The name the old app had beside the folder.
    static let place = "place"
    /// The process that is working in the folder.
    static let owner = "pid"
    /// The install command's lock, which is its alone to take over.
    static let lock = prefix + "lock"

    public enum Failure: Error, Equatable { case notMade }

    /// A new folder beside the app, only this user's.
    public static func make(beside app: String) throws -> String {
        let parent = (app as NSString).deletingLastPathComponent
        var template = Array((parent + "/" + prefix + "XXXXXX").utf8CString)
        let made: String? = template.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress, let path = mkdtemp(base) else { return nil }
            return String(cString: path)
        }
        guard let made else { throw Failure.notMade }
        try? (app as NSString).lastPathComponent.write(toFile: made + "/" + place, atomically: true, encoding: .utf8)
        try? String(getpid()).write(toFile: made + "/" + owner, atomically: true, encoding: .utf8)
        return made
    }

    public enum Swap: Equatable, Sendable {
        /// The new app is in place; the old one stays in the folder until the next start.
        case swapped
        /// Nothing changed: the old app is where it was.
        case unchanged
        /// The old app could not be put back: it is at this path.
        case stranded(String)
    }

    public enum Exchange: Equatable, Sendable {
        case done
        case failed
        /// The volume, or the system, can't swap two names in one step.
        case unsupported
    }

    /// Puts the new app in the app's place and the old one in the folder as `old.app`. In one step
    /// where that can be done, so that the place is never empty; else by two renames, and when the
    /// second fails the old one back.
    public static func swap(app: String, new: String, staging: String,
                            exchange: (String, String) -> Exchange = UpdateStaging.exchange,
                            move: (String, String) -> Bool = UpdateStaging.rename) -> Swap {
        let kept = staging + "/" + old
        guard !FileManager.default.fileExists(atPath: kept) else { return .unchanged }
        switch exchange(new, app) {
        case .done:
            // The old app is now where the new one was. Left under that name, the folder still goes
            // at the next start.
            _ = move(new, kept)
            return .swapped
        case .failed:
            return .unchanged
        case .unsupported:
            guard move(app, kept) else { return .unchanged }
            if move(new, app) { return .swapped }
            return move(kept, app) ? .unchanged : .stranded(kept)
        }
    }

    /// Swaps what two paths name, atomically (macOS).
    public static func exchange(_ a: String, _ b: String) -> Exchange {
        #if canImport(Darwin)
        if renamex_np(a, b, UInt32(RENAME_SWAP)) == 0 { return .done }
        return errno == ENOTSUP || errno == EINVAL ? .unsupported : .failed
        #else
        return .unsupported
        #endif
    }

    /// Whether the app on disk there is this one, in this version.
    public static func holds(app: String, bundleID: String, version: ReleaseVersion) -> Bool {
        guard let data = FileManager.default.contents(atPath: app + "/Contents/Info.plist"),
              let info = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
        else { return false }
        return info["CFBundleIdentifier"] as? String == bundleID
            && (info["CFBundleShortVersionString"] as? String).flatMap { ReleaseVersion($0) } == version
    }

    /// A rename on the volume: never a copy.
    public static func rename(_ from: String, _ to: String) -> Bool {
        #if canImport(Darwin)
        Darwin.rename(from, to) == 0
        #else
        Glibc.rename(from, to) == 0
        #endif
    }

    /// Removes the folders left beside the running app. One that holds an old app stays unless the
    /// running app is the one in the place that app came from.
    public static func sweep(running: String) {
        let files = FileManager.default
        let app = URL(fileURLWithPath: running).resolvingSymlinksInPath()
        let parent = app.deletingLastPathComponent().path
        for name in (try? files.contentsOfDirectory(atPath: parent)) ?? [] where name.hasPrefix(prefix) && name != lock {
            let folder = parent + "/" + name
            // Not a link to somewhere else.
            guard (try? files.attributesOfItem(atPath: folder))?[.type] as? FileAttributeType == .typeDirectory else { continue }
            // The install command, or another copy of the app, is at work in it.
            if let text = try? String(contentsOfFile: folder + "/" + owner, encoding: .utf8),
               let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
               pid > 0, pid != getpid(), kill(pid, 0) == 0 || errno == EPERM { continue }
            if files.fileExists(atPath: folder + "/" + old) {
                let from = (try? String(contentsOfFile: folder + "/" + place, encoding: .utf8)) ?? "Cerea.app"
                let own = parent + "/" + from.trimmingCharacters(in: .newlines)
                guard files.fileExists(atPath: own), app.path == own else { continue }
            }
            try? files.removeItem(atPath: folder)
        }
    }
}
