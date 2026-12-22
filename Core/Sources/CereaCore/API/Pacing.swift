import Foundation

/// Time and chance, so that the tests hold them still.
public struct Pacing: Sendable {
    public var now: @Sendable () -> Date
    public var sleep: @Sendable (TimeInterval) async throws -> Void
    /// In 0..<1.
    public var random: @Sendable () -> Double

    public init(now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (TimeInterval) async throws -> Void,
                random: @escaping @Sendable () -> Double) {
        self.now = now; self.sleep = sleep; self.random = random
    }

    public static let real = Pacing(now: { Date() },
                                    sleep: { try await Task.sleep(nanoseconds: UInt64(max(0, $0) * 1_000_000_000)) },
                                    random: { Double.random(in: 0..<1) })

    /// Doubling from half a second to 30, somewhere in the upper half.
    func backoff(_ attempt: Int) -> TimeInterval {
        let full = min(30, 0.5 * pow(2, Double(min(attempt, 10))))
        return full / 2 + random() * full / 2
    }
}
