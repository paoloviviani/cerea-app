import Foundation

/// Whether a question's fields are filled in enough to send.
public enum AnswerRules {
    public static func isFilled(_ values: [String]) -> Bool {
        values.contains { !$0.allSatisfy(\.isWhitespace) }
    }

    /// Every required field has an answer, and no "Something else" is chosen and left empty.
    /// `values` holds what is chosen or typed, by field id; `others` what is typed for the fields
    /// whose "Something else" is chosen.
    public static func complete(required: [String], values: [String: [String]], others: [String] = []) -> Bool {
        required.allSatisfy { isFilled(values[$0] ?? []) } && others.allSatisfy { isFilled([$0]) }
    }
}
