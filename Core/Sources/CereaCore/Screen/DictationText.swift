import Foundation

/// Spoken words put into a message at the caret, with the spaces they need.
public enum DictationText {
    /// `caret` counts UTF-16 units, as text views do. Returns the new text and where the caret goes.
    public static func insert(_ words: String, into text: String, at caret: Int) -> (text: String, caret: Int) {
        let all = text as NSString
        var at = min(max(caret, 0), all.length)
        // Never inside a character made of several units.
        if at < all.length { at = all.rangeOfComposedCharacterSequence(at: at).location }
        let before = all.substring(to: at), after = all.substring(from: at)
        var piece = words
        if let last = before.last, !last.isWhitespace { piece = " " + piece }
        if let first = after.first, !first.isWhitespace, !first.isPunctuation { piece += " " }
        return (before + piece + after, at + (piece as NSString).length)
    }
}
