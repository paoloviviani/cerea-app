import Foundation

/// A message to send. The app makes both ids, once, and keeps them over retries: the server takes
/// the same ids with the same content once (ADR 0169, section 7).
public struct OutgoingMessage: Equatable, Sendable {
    public var conversationID: String
    public var messageID: String
    public var replyID: String
    /// What it follows; nil starts the conversation.
    public var parentID: String?
    public var text: String
    public var uploadIDs: [String]

    public init(conversationID: String, text: String, parentID: String? = nil, uploadIDs: [String] = [],
                messageID: String = UUID().uuidString.lowercased(), replyID: String = UUID().uuidString.lowercased()) {
        self.conversationID = conversationID; self.text = text; self.parentID = parentID
        self.uploadIDs = uploadIDs; self.messageID = messageID; self.replyID = replyID
    }
}

/// The ids the server took: follow `replyID`.
public struct SentMessage: Equatable, Sendable {
    public var messageID: String
    public var replyID: String
    public init(messageID: String, replyID: String) { self.messageID = messageID; self.replyID = replyID }
}

/// How a screen sends. To be implemented when the server publishes the route; a reply already
/// running on the branch is then `APIError` `reply_running`.
public protocol MessageSender: Sendable {
    func send(_ message: OutgoingMessage) async throws -> SentMessage
}

public struct SendingUnavailable: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    public init() {}
    public var description: String { "Sending a message is not available on this server yet." }
    public var errorDescription: String? { description }
}

/// The API has no route to send with yet.
public struct UnavailableSender: MessageSender {
    public init() {}
    public func send(_ message: OutgoingMessage) async throws -> SentMessage { throw SendingUnavailable() }
}
