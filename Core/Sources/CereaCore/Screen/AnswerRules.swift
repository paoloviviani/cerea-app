import Foundation

/// Whether a question's fields are filled in enough to send.
public enum AnswerRules {
    public static func isFilled(_ values: [String]) -> Bool {
        values.contains { !$0.allSatisfy(\.isWhitespace) }
    }

    /// Every required field has an answer. `values` holds what is chosen or typed, by field id.
    public static func complete(required: [String], values: [String: [String]]) -> Bool {
        required.allSatisfy { isFilled(values[$0] ?? []) }
    }
}
