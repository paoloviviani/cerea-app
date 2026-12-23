import Foundation

/// A message to send. The app makes both ids, once, and keeps them over retries: the server takes
/// the same ids with the same content once (ADR 0169, section 7).
public struct OutgoingMessage: Equatable, Sendable {
    public enum Mode: String, Sendable {
        /// A new message after `parentID`.
        case send
        /// `targetID`, a message of the user's, written again as a new branch.
        case edit
        /// `targetID`, a reply, asked again as a new branch. No user message and no text.
        case retry
    }

    public var mode: Mode
    public var conversationID: String
    public var messageID: String
    public var replyID: String
    /// What it follows; nil starts the conversation.
    public var parentID: String?
    public var targetID: String?
    public var text: String
    public var uploadIDs: [String]

    public init(conversationID: String, text: String, parentID: String? = nil, uploadIDs: [String] = [],
                messageID: String = UUID().uuidString.lowercased(), replyID: String = UUID().uuidString.lowercased(),
                mode: Mode = .send, targetID: String? = nil) {
        self.mode = mode; self.targetID = targetID
        self.conversationID = conversationID; self.text = text; self.parentID = parentID
        self.uploadIDs = uploadIDs; self.messageID = messageID; self.replyID = replyID
    }
}

/// The ids the server took: follow `replyID`, from after `eventNumber`.
public struct SentMessage: Decodable, Equatable, Sendable {
    public var messageID: String
    public var replyID: String
    public var eventNumber: Int
    private enum CodingKeys: String, CodingKey { case messageID = "messageId", replyID = "replyId", eventNumber }
    public init(messageID: String, replyID: String, eventNumber: Int = 0) {
        self.messageID = messageID; self.replyID = replyID; self.eventNumber = eventNumber
    }
}

/// How a screen sends. A reply already running on the branch is `APIError` `reply_running`.
public protocol MessageSender: Sendable {
    func send(_ message: OutgoingMessage) async throws -> SentMessage
}
