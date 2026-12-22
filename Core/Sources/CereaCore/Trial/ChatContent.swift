import Foundation

/// A long conversation that is the same on every run.
public enum ChatContent {
    public struct Message: Identifiable, Equatable, Sendable {
        public var id: Int
        public var isUser: Bool
        public var text: String
        public init(id: Int, isUser: Bool, text: String) { self.id = id; self.isUser = isUser; self.text = text }
    }

    /// SplitMix64.
    public struct Random: RandomNumberGenerator, Sendable {
        private var state: UInt64
        public init(seed: UInt64) { state = seed }
        public mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func pick<T>(_ list: [T]) -> T { list[below(list.count)] }
    }

    private static let words = ("the server keeps a list of open sessions and each client reads it when the page loads a "
        + "request is checked against the stored key before any value is returned so that later calls can reuse the same "
        + "connection without asking again which makes the whole exchange shorter for users on slow networks").split(separator: " ").map(String.init)

    private static func sentence(_ r: inout Random) -> String {
        var s = (0..<(7 + r.below(14))).map { _ in r.pick(words) }.joined(separator: " ")
        s = s.prefix(1).uppercased() + s.dropFirst()
        switch r.below(8) {
        case 0: s += " with **careful** handling"
        case 1: s += " using `cache.lookup(key)`"
        case 2: s += " (see [the notes](https://example.invalid/notes))"
        case 3: s += " where $x_i^2 \\le n$"
        case 4: s += " and *nothing else*"
        default: break
        }
        return s + "."
    }

    private static func paragraph(_ r: inout Random) -> String { (0..<(1 + r.below(4))).map { _ in sentence(&r) }.joined(separator: " ") }

    private static func block(_ kind: Int, _ r: inout Random) -> String {
        switch kind {
        case 0:
            let lines = (0..<(5 + r.below(20))).map { i in "    let value\(i) = store.read(\"\(r.pick(words))\", limit: \(r.below(1000)))" }
            return "```swift\nfunc load(_ store: Store) throws {\n" + lines.joined(separator: "\n") + "\n}\n```"
        case 1:
            let rows = (0..<(3 + r.below(6))).map { i in "| \(r.pick(words)) \(i) | \(r.below(10_000)) | \(sentence(&r)) |" }
            return "| Name | Count | Note |\n| --- | ---: | --- |\n" + rows.joined(separator: "\n")
        case 2:
            return (0..<(3 + r.below(5))).map { _ in "- \(sentence(&r))\n  - \(sentence(&r))" }.joined(separator: "\n")
        case 3:
            return (1...(3 + r.below(4))).map { "\($0). \(sentence(&r))" }.joined(separator: "\n")
        case 4:
            return "$$\n\\sum_{k=1}^{\(2 + r.below(90))} \\frac{1}{k^2} = \\int_0^1 f(x)\\,dx\n$$"
        case 5:
            return "## " + r.pick(words).capitalized + " and " + r.pick(words)
        case 6:
            return "> " + sentence(&r)
        default:
            return paragraph(&r)
        }
    }

    public static func messages(count: Int = 500, seed: UInt64 = 1) -> [Message] {
        var r = Random(seed: seed)
        var out: [Message] = []
        var replies = 0
        for i in 0..<count {
            if i % 2 == 0 {
                out.append(Message(id: i, isUser: true, text: sentence(&r)))
            } else {
                var parts = [paragraph(&r)]
                // Each reply leads with the next kind in turn, so all of them appear.
                parts.append(block(replies % 7, &r))
                for _ in 0..<r.below(3) { parts.append(block(r.below(10), &r)) }
                parts.append(paragraph(&r))
                replies += 1
                out.append(Message(id: i, isUser: false, text: parts.joined(separator: "\n\n")))
            }
        }
        return out
    }

    /// The reply streamed at the end, cut into token-sized pieces (about four characters each).
    public static func streamingTokens(count: Int = 750, seed: UInt64 = 2) -> [String] {
        var r = Random(seed: seed)
        var tokens: [String] = []
        var kind = 0
        while tokens.count < count {
            var piece = Substring(block(kind % 8 == 7 ? 7 : kind % 8, &r) + "\n\n")
            kind += 1
            while !piece.isEmpty {
                let n = 2 + r.below(5)
                tokens.append(String(piece.prefix(n)))
                piece = piece.dropFirst(n)
            }
        }
        return Array(tokens.prefix(count))
    }
}
