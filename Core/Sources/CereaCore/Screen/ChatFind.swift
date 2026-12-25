import Foundation

/// One piece of text of a chat as it is shown: a paragraph, a code block, a table cell.
public struct FindSegment: Equatable, Sendable {
    public var message: String
    /// Which view shows it.
    public var place: String
    public var text: String
    /// Folds that must be open for it to be seen.
    public var opens: [String]

    public init(message: String, place: String, text: String, opens: [String] = []) {
        self.message = message
        self.place = place
        self.text = text
        self.opens = opens
    }
}

/// One occurrence: the `ordinal`th in its segment, counting from 0.
public struct FindHit: Equatable, Sendable {
    public var message: String
    public var place: String
    public var ordinal: Int
    public var opens: [String]
    /// How far into its text it starts, 0 to 1.
    public var fraction: Double

    public func same(as other: FindHit) -> Bool { place == other.place && ordinal == other.ordinal }
}

/// Find in a chat: the occurrences of the words typed, and the one shown.
public struct ChatFind: Equatable, Sendable {
    public private(set) var query = ""
    public private(set) var hits: [FindHit] = []
    public private(set) var current: Int?

    public init() {}

    public var hit: FindHit? { current.map { hits[$0] } }

    /// Where `query` stands in `text`, in characters. Case and accents do not matter.
    public static func ranges(of query: String, in text: String) -> [Range<Int>] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        var out: [Range<Int>] = []
        var from = text.startIndex, at = 0
        while from < text.endIndex,
              let found = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex),
              !found.isEmpty {
            at += text.distance(from: from, to: found.lowerBound)
            let length = text.distance(from: found.lowerBound, to: found.upperBound)
            out.append(at..<(at + length))
            at += length
            from = found.upperBound
        }
        return out
    }

    /// The words or the chat changed. The occurrence shown stays the same one while it is there.
    /// New words show the last one, which is where the user reads.
    public mutating func update(query: String, segments: [FindSegment]) {
        let shown = query == self.query ? hit : nil
        let before = current
        self.query = query
        hits = segments.flatMap { segment -> [FindHit] in
            let count = Double(max(1, segment.text.count))
            return Self.ranges(of: query, in: segment.text).enumerated().map { ordinal, range in
                FindHit(message: segment.message, place: segment.place, ordinal: ordinal, opens: segment.opens,
                        fraction: Double(range.lowerBound) / count)
            }
        }
        if hits.isEmpty { current = nil }
        else if let shown { current = hits.firstIndex { $0.same(as: shown) } ?? min(before ?? 0, hits.count - 1) }
        else { current = hits.count - 1 }
    }

    /// The next or, with -1, the one before; past an end it goes round.
    public mutating func step(_ by: Int) {
        guard !hits.isEmpty else { return }
        current = (((current ?? 0) + by) % hits.count + hits.count) % hits.count
    }
}
