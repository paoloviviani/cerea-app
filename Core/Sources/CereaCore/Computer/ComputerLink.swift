#if os(macOS) || os(Linux)
import Foundation

/// Whether galopin has its connection to the server, from the lines it writes.
final class ComputerLink: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false

    var isUp: Bool { lock.lock(); defer { lock.unlock() }; return up }

    func received(_ line: String) {
        let now: Bool
        if line.contains("link: connected (") {
            now = true
        } else if line == GalopinSupervisor.startLine || line.contains("link: disconnected") {
            // Other commands write a line of their own while this one runs on.
            now = false
        } else {
            return
        }
        lock.lock(); up = now; lock.unlock()
    }
}
#endif
