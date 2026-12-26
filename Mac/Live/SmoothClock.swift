#if DEBUG
import AppKit
import CereaCore

/// The measure of the `--smooth` run: every stretch the main thread was busy for longer than a frame
/// while a chat is scrolled or a reply is written, with what was redone in it, and every change of
/// what is on screen after a click. Times are milliseconds from `begin`.
@MainActor
final class SmoothClock {
    private struct Hitch { var at: Int, length: Int, bodies: Int, transcripts: Int, applies: Int, grew: Int }

    private var hitches: [Hitch] = []
    private var start = 0.0, woke = 0.0
    private var observer: CFRunLoopObserver?
    private var last = (bodies: 0, transcripts: 0, applies: 0, height: 0.0)
    private var seen: [String: String] = [:]
    private(set) var changes: [String] = []
    /// What is watched after each turn of the run loop: a name and its value.
    var watched: () -> [(String, String)] = { [] }
    var height: () -> Double = { 0 }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func counts() -> (bodies: Int, transcripts: Int, applies: Int, height: Double) {
        let c = OpeningClock.shared
        return (c.total(.messageBody), c.total(.transcriptBody), c.total(.apply), height())
    }

    func begin() {
        hitches = []
        changes = []
        seen = Dictionary(watched(), uniquingKeysWith: { $1 })
        last = counts()
        start = now
        woke = start
        let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue
        // Last of the observers: after SwiftUI and Core Animation.
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, CFIndex.max) { [weak self] _, activity in
            MainActor.assumeIsolated { self?.turned(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func turned(_ activity: CFRunLoopActivity) {
        if activity == .afterWaiting { woke = now; return }
        let length = now - woke
        let counts = counts()
        if length > 1 / 60 {
            hitches.append(Hitch(at: Int((woke - start) * 1000), length: Int(length * 1000),
                                 bodies: counts.bodies - last.bodies, transcripts: counts.transcripts - last.transcripts,
                                 applies: counts.applies - last.applies, grew: Int(counts.height - last.height)))
        }
        last = counts
        for (name, value) in watched() where seen[name] != value {
            changes.append("\(Int((now - start) * 1000)) \(name) \(seen[name] ?? "-") > \(value)")
            seen[name] = value
        }
    }

    /// Stops, and says how it went; the longest hitches with what was done in them.
    func end(_ worst: Int = 8) -> String {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        let lengths = hitches.map(\.length)
        func over(_ limit: Int) -> Int { lengths.filter { $0 > limit }.count }
        let list = hitches.sorted { $0.length > $1.length }.prefix(worst).sorted { $0.at < $1.at }.map {
            "\($0.at)+\($0.length)(messages \($0.bodies), transcript \($0.transcripts), applies \($0.applies), height \($0.grew))"
        }
        return "\(Int((now - start) * 1000)) ms; over 16: \(lengths.count), over 33: \(over(33)), over 100: \(over(100)), "
            + "longest \(lengths.max() ?? 0), busy \(lengths.reduce(0, +)); " + list.joined(separator: " ")
    }
}
#endif
