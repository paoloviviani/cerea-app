import CereaCore
import Foundation

@MainActor
enum ChatWiring {
    static func actions(_ engine: ChatEngine) -> ChatActions {
        var actions = ChatActions()
        actions.wholeTool = { await engine.wholeTool(message: $0, tool: $1).map { ToolWhole(arguments: $0.arguments, result: $0.result) } }
        actions.continueReply = { engine.continueReply($0, saying: $1) }
        actions.retryModel = { engine.retry($0, model: $1) }
        actions.retryEffort = { engine.retry($0, effort: $1) }
        actions.cost = { await engine.cost(of: $0) }
        return actions
    }
}
