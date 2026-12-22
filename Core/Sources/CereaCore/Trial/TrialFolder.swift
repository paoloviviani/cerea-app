import Foundation

/// A folder the trial may later delete. It carries a marker only when the trial itself made it: a
/// folder that was already there is the owner's, and is neither marked nor written to.
public enum TrialFolder {
    public static let marker = ".cerea-trial"

    public struct NotMadeByTheTrial: Error, CustomStringConvertible, LocalizedError {
        public var path: String
        public var description: String {
            "\(path) already exists and was not made by this trial, so it is left alone. Rename or move it, then try again."
        }
        public var errorDescription: String? { description }
    }

    /// Makes `path` with the marker, or accepts it when it already carries one.
    public static func claim(_ path: String) throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: path, withIntermediateDirectories: false)
        } catch {
            var isDirectory: ObjCBool = false
            let isLink = (try? fm.destinationOfSymbolicLink(atPath: path)) != nil
            guard isLink || fm.fileExists(atPath: path, isDirectory: &isDirectory) else { throw error }
            if !isLink, isDirectory.boolValue, fm.fileExists(atPath: path + "/" + marker) { return }
            throw NotMadeByTheTrial(path: path)
        }
        do {
            try Data("made by CereaTrial\n".utf8).write(to: URL(fileURLWithPath: path + "/" + marker))
        } catch {
            try? fm.removeItem(atPath: path)
            throw error
        }
    }
}
