import CereaCore
import Foundation

@MainActor
enum ChatWiring {
    static func actions(_ engine: ChatEngine) -> ChatActions {
        var actions = ChatActions()
        actions.wholeTool = { await engine.wholeTool(message: $0, tool: $1).map { ToolWhole(arguments: $0.arguments, result: $0.result) } }
        return actions
    }
}
