import Foundation

/// The blocks of an answer, with lines that belong together kept together: list items make one list
/// and quoted lines one quote, so they can be spaced as such.
public enum MarkdownGroup: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let marker: String
        public let text: String
        public let depth: Int
        public init(marker: String, text: String, depth: Int) { self.marker = marker; self.text = text; self.depth = depth }
    }
    case list([Item])
    case quote(String)
    case block(MarkdownBlock)

    public static func group(_ blocks: [MarkdownBlock]) -> [MarkdownGroup] {
        var out: [MarkdownGroup] = []
        // Gathered and added whole: adding to what `out` holds would copy it each time.
        var items: [Item] = [], lines: [String] = []
        func close() {
            if !items.isEmpty { out.append(.list(items)); items = [] }
            if !lines.isEmpty { out.append(.quote(lines.joined(separator: "\n"))); lines = [] }
        }
        for block in blocks {
            switch block {
            case .bullet: if !lines.isEmpty { close() }
            case .quote: if !items.isEmpty { close() }
            default: close()
            }
            switch block {
            case let .bullet(marker, text, depth):
                let item = Item(marker: marker, text: text, depth: depth)
                items.append(item)
            case .quote(let text):
                lines.append(text)
            default:
                out.append(.block(block))
            }
        }
        close()
        return out
    }
}
