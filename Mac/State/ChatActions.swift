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
}
