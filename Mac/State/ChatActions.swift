import CereaCore
import Foundation

/// A call's input and output as the server keeps them.
struct ToolWhole: Equatable {
    var arguments: String?
    var result: String?
}

/// What the screens inside a chat ask for, besides `MacActions`. `Mac/Live/ChatWiring.swift` fills it.
struct ChatActions {
    var wholeTool: @MainActor (_ message: String, _ tool: String) async -> ToolWhole? = { _, _ in nil }
    /// Nil: not offered.
    var continueReply: (@MainActor (_ message: String, _ words: String) -> Void)? = nil
    var retryModel: (@MainActor (_ message: String, _ model: String) -> Void)? = nil
    var retryEffort: (@MainActor (_ message: String, _ level: String) -> Void)? = nil
    var cost: (@MainActor (_ message: String) async -> MessageCost?)? = nil
}
