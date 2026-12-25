import Foundation

/// The dots of the "Starlight" background: where each is at a time, and which are near enough to be
/// joined by a line. As the web interface's, without its pointer effects.
public struct Starfield: Equatable, Sendable {
    public struct Dot: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var radius: Double
    }
    public struct Link: Equatable, Sendable {
        public var from: Int
        public var to: Int
        /// 1 where they touch, 0 at the reach of a line.
        public var strength: Double
    }
    public static let reach = 110.0
    /// Drawn this far past each edge, so a dot does not appear or vanish in sight.
    static let margin = 20.0

    /// More on a larger pane, but never so many that drawing them costs much.
    public static func count(width: Double, height: Double) -> Int {
        min(90, max(40, Int((width * height / 26_000).rounded())))
    }

    /// The same dots at the same time every time: nothing is kept between drawings. Each drifts a
    /// few points a second and comes back on the other side.
    public static func dots(width: Double, height: Double, at seconds: Double) -> [Dot] {
        guard width > 0, height > 0 else { return [] }
        var random = Seeded(state: 0x9E37_79B9_7F4A_7C15)
        let wide = width + 2 * margin, high = height + 2 * margin
        return (0..<count(width: width, height: height)).map { _ in
            let x = random.next() * wide, y = random.next() * high
            let vx = (random.next() - 0.5) * 10, vy = (random.next() - 0.5) * 10
            return Dot(x: wrap(x + vx * seconds, wide) - margin, y: wrap(y + vy * seconds, high) - margin,
                       radius: 1 + random.next() * 1.6)
        }
    }

    public static func links(_ dots: [Dot]) -> [Link] {
        var out: [Link] = []
        for i in dots.indices {
            for j in dots.indices where j > i {
                let dx = dots[i].x - dots[j].x, dy = dots[i].y - dots[j].y
                let far = (dx * dx + dy * dy).squareRoot()
                if far <= reach { out.append(Link(from: i, to: j, strength: 1 - far / reach)) }
            }
        }
        return out
    }

    private static func wrap(_ value: Double, _ size: Double) -> Double {
        let rest = value.truncatingRemainder(dividingBy: size)
        return rest < 0 ? rest + size : rest
    }

    /// A small generator with a fixed start, so the sky is the same at every launch.
    private struct Seeded {
        var state: UInt64
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
    }
}
