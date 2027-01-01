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

    /// Renames the app into the folder as `old.app` and the new one into its place; when that fails,
    /// the old one back.
    public static func swap(app: String, new: String, staging: String,
                            move: (String, String) -> Bool = UpdateStaging.rename) -> Swap {
        let kept = staging + "/" + old
        guard !FileManager.default.fileExists(atPath: kept), move(app, kept) else { return .unchanged }
        if move(new, app) { return .swapped }
        return move(kept, app) ? .unchanged : .stranded(kept)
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
        for name in (try? files.contentsOfDirectory(atPath: parent)) ?? [] where name.hasPrefix(prefix) {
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
