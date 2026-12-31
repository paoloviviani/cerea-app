import CereaCore
import Foundation

/// A long paste is attached as a file.
extension LongPaste {
    static func attaches(_ text: String) -> Bool { isLong(text) }

    static func fileName(_ text: String) -> String {
        L("Pasted text") + (isJSON(text) ? ".json" : ".txt")
    }
}
