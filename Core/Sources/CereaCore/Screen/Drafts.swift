import Foundation

/// What the user has typed and not sent, one per chat. A chat with no id yet has its own.
public struct Drafts: Codable, Equatable, Sendable {
    private var byChat: [String: String] = [:]
    public static let newChat = ""

    public init() {}

    public subscript(_ chat: String?) -> String {
        get { byChat[chat ?? Self.newChat] ?? "" }
        set {
            // Only blank text is forgotten; kept text is never trimmed.
            byChat[chat ?? Self.newChat] = newValue.allSatisfy(\.isWhitespace) ? nil : newValue
        }
    }

    public mutating func remove(_ chat: String) { byChat[chat] = nil }
    public var count: Int { byChat.count }
}
