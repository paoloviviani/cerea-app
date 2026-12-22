import Foundation

/// Whether what was copied by hand spans a whole reply: it must hold both the first and the last
/// block of one assistant message. Only letters are compared, because the renderers differ in the
/// spaces, bullets and marks they put on the clipboard.
public enum SelectionCheck {
    static func letters(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) }.map(Character.init))
    }

    /// The text a renderer shows for a block: Markdown marks and link addresses removed.
    static func shown(_ block: MarkdownBlock) -> String {
        let raw: String
        switch block {
        case .paragraph(let t), .quote(let t), .math(let t): raw = t
        case .heading(_, let t): raw = t
        case .bullet(_, let t, _): raw = t
        case .code(_, let t): raw = t
        case .table(let rows): raw = rows.flatMap { $0 }.joined(separator: " ")
        case .rule: raw = ""
        }
        return raw.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
    }

    /// The id of the first assistant message wholly inside `copied`, or nil.
    public static func wholeReply(in copied: String, messages: [ChatContent.Message]) -> Int? {
        let haystack = letters(copied)
        for message in messages where !message.isUser {
            let blocks = MarkdownBlock.parse(message.text).map { letters(shown($0)) }.filter { !$0.isEmpty }
            guard blocks.count > 1, let first = blocks.first, let last = blocks.last else { continue }
            if haystack.contains(first) && haystack.contains(last) { return message.id }
        }
        return nil
    }
}
